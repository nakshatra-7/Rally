import Foundation

enum SpendingAxis: String, CaseIterable, Identifiable {
    case category = "Categories"
    case merchant = "Merchants"
    case wallet = "Wallets"
    case method = "Methods"
    case group = "Groups"

    var id: Self { self }
    var basis: String {
        switch self {
        case .wallet, .method: "Gross purchases I paid for"
        case .group: "My share of group bills"
        default: "My spending after returns"
        }
    }

    func value(_ payment: Payment, in month: Month, paid: Bool? = nil) -> Paise {
        if let paid {
            if self == .group {
                let parts = month.returns.shares(payment)
                return paid ? month.returns.funding(payment, shares: parts).first ?? 0 : parts.first ?? 0
            }
            return paid ? payment.funded : month.cost(payment)
        }
        return defaultValue(payment, in: month)
    }
    private func defaultValue(_ payment: Payment, in month: Month) -> Paise {
        switch self {
        case .wallet, .method: payment.funded
        case .group: month.returns.shares(payment).first ?? 0
        default: month.cost(payment)
        }
    }
}

struct PurchaseStats {
    let total: Paise
    let count: Int

    init(_ items: [Payment], axis: SpendingAxis, month: Month, portion: ((Payment) -> Paise)? = nil) {
        let amounts = items.map { portion?($0) ?? axis.value($0, in: month) }.filter { $0 > 0 }
        total = amounts.reduce(0, +)
        count = amounts.count
    }

    var average: Paise { count == 0 ? 0 : (total + Int64(count / 2)) / Int64(count) }
    var description: String {
        count == 0 ? "No purchases" : "\(count) \(count == 1 ? "purchase" : "purchases") averaging \(average.money)"
    }
}

struct SpendingRow: Identifiable {
    let id: String
    let title: String
    let axis: SpendingAxis
    let items: [Payment]
    let now: PurchaseStats
    let before: PurchaseStats
    var delta: Paise { now.total - before.total }

    // Hold the earlier average constant, then attribute the rest to a change in ticket size.
    // Round one component only, so the two effects always add back to the exact change.
    var effects: (frequency: Paise, average: Paise)? {
        guard before.count > 0, now.count > 0 else { return nil }
        let count = Paise(before.count)
        let product = before.total.multipliedFullWidth(by: Paise(now.count))
        let (quotient, remainder) = count.dividingFullWidth(product)
        let expected = quotient + (2 * remainder >= count ? 1 : 0)
        return (expected - before.total, now.total - expected)
    }

    var explanation: String? {
        guard let effects else { return nil }
        let difference = now.count - before.count
        var parts: [String] = []
        if difference != 0 {
            let noun = abs(difference) == 1 ? "purchase" : "purchases"
            let count = abs(difference) == 1 ? "One" : String(abs(difference))
            let effect = difference > 0 ? "added" : "reduced spending by"
            parts.append("\(count) \(difference > 0 ? "extra" : "fewer") \(noun) \(effect) \(abs(effects.frequency).money) at the earlier average.")
        }
        if effects.average != 0 {
            parts.append("The \(effects.average > 0 ? "higher" : "lower") average \(effects.average > 0 ? "added" : "cut") \(abs(effects.average).money).")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

struct GroupMonth {
    let opening: Paise
    let funded: Paise
    let share: Paise
    let received: Paise
    let sent: Paise
    let settlements: [Payment]
    var closing: Paise { opening + funded - share - received + sent }

    init(id: UUID, start: Date, end: Date, items: [Payment], returns: ReturnBook) {
        var previous: Paise = 0
        var paid: Paise = 0
        var mine: Paise = 0
        var repayments: [Payment] = []
        for item in items where item.groupID == id && !item.possibleDuplicate && item.date < end {
            if item.kind == .purchase {
                let shares = returns.shares(item)
                let shared = returns.funding(item, shares: shares).first ?? 0
                let cost = shares.first ?? 0
                if item.date < start { previous += shared - cost }
                else { paid += shared; mine += cost }
            } else if item.kind == .settlement, item.payer == 0 || item.receiver == 0 {
                if item.date < start { previous += item.payer == 0 ? item.amount : -item.amount }
                else { repayments.append(item) }
            }
        }
        opening = previous
        funded = paid
        share = mine
        settlements = repayments
        received = repayments.filter { $0.receiver == 0 }.reduce(0) { $0 + $1.amount }
        sent = repayments.filter { $0.payer == 0 }.reduce(0) { $0 + $1.amount }
    }
}

struct MonthPoint: Identifiable {
    let id: Date
    let label: String
    let amount: Paise
    let recorded: Bool
}

struct SpendingReport {
    var paidBasis: Bool?
    let start: Date
    let end: Date
    let current: Bool
    let month: Month
    let previous: Month
    let comparisonPeriod: String
    let catalog: CategoryCatalog
    private let items: [Payment]
    private let groupNames: [UUID: String]

    static func start(of date: Date) -> Date { Month.calendar.dateInterval(of: .month, for: date)!.start }
    static func offset(_ date: Date, by n: Int) -> Date {
        Month.calendar.date(byAdding: .month, value: n, to: start(of: date))!
    }
    static func label(_ date: Date, format: String = "MMMM yyyy") -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_IN")
        formatter.timeZone = Month.calendar.timeZone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }

    init(_ date: Date, payments: [Payment], groups: [SplitGroup], catalog: CategoryCatalog, today: Date = .now) {
        let calendar = Month.calendar
        let from = Self.start(of: date)
        let prior = Self.offset(from, by: -1)
        let active = from == Self.start(of: today)
        let day = calendar.component(.day, from: today)
        let through = active ? calendar.date(byAdding: .day, value: day, to: from)! : Self.offset(from, by: 1)
        let priorEnd = active ? min(from, calendar.date(byAdding: .day, value: day, to: prior)!) : from
        let visible = payments.filter { $0.mergedIntoID == nil && $0.date <= today }
        start = from
        end = through
        items = visible
        current = active
        self.catalog = catalog
        groupNames = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0.name) })
        // Returns posted later adjust the purchase month in both comparison windows.
        month = Month(from, visible)
        previous = Month(prior, visible.filter { $0.kind.isReturn || $0.date < priorEnd })
        comparisonPeriod = priorEnd == from ? Self.label(prior, format: "MMMM") :
            "1–\(day) \(Self.label(prior, format: "MMM"))"
    }

    var period: String {
        current ? "Through \(Self.label(Month.calendar.date(byAdding: .day, value: -1, to: end)!, format: "d MMM"))" : "Full month"
    }
    var review: [Payment] {
        items.filter { $0.date >= start && $0.date < end && month.returns.needsReview($0) }
    }
    var activity: [Payment] { items.filter { $0.date >= start && $0.date < end } }
    var returned: Paise { month.purchases.reduce(0) { $0 + $1.personal - month.cost($1) } }
    var covered: Paise { month.purchases.reduce(0) { $0 + max(0, $1.funded - $1.personal) } }
    var borrowed: Paise { month.purchases.reduce(0) { $0 + max(0, $1.personal - $1.funded) } }
    var comparison: String {
        guard !activity.isEmpty else { return "No activity recorded for this month" }
        guard !previous.purchases.isEmpty else { return "No purchases recorded for \(comparisonPeriod)" }
        let delta = month.spent - previous.spent
        return delta == 0 ? "Level with \(comparisonPeriod)" :
            "\(abs(delta).money) \(delta > 0 ? "more" : "less") than \(comparisonPeriod)"
    }
    var highlight: String? {
        guard !activity.isEmpty else { return nil }
        let categories = rows(.category)
        if !previous.purchases.isEmpty {
            let up = categories.filter { $0.delta > 0 }.max { $0.delta < $1.delta }
            let down = categories.filter { $0.delta < 0 }.min { $0.delta < $1.delta }
            let reasons = [up, down].compactMap { row -> String? in
                guard let row else { return nil }
                return "\(row.title) \(row.delta > 0 ? "rose" : "fell") by \(abs(row.delta).money)"
            }
            if !reasons.isEmpty { return reasons.joined(separator: " · ") }
        }
        guard let first = categories.first, first.now.total > 0 else { return nil }
        return "\(first.title) led at \(first.now.total.money) across \(first.now.count) \(first.now.count == 1 ? "purchase" : "purchases")."
    }

    private func key(_ payment: Payment, axis: SpendingAxis) -> String? {
        switch axis {
        case .category: return catalog.root(payment.category)
        case .merchant: return payment.ruleKey
        case .wallet:
            guard payment.payer == 0 else { return paidBasis == false ? "Shared · paid by others" : nil }
            return payment.account?.id.uuidString ?? "unassigned:\(payment.walletLabel)"
        case .method: return payment.payer == 0 ? payment.method : paidBasis == false ? "Paid by others" : nil
        case .group: return payment.groupID?.uuidString
        }
    }

    private func title(_ id: String, axis: SpendingAxis, example: Payment?) -> String {
        switch axis {
        case .category: return catalog.title(id)
        case .merchant: return example?.name ?? id
        case .method: return id == "Group" ? "Group entry" : id
        case .wallet: return id.hasPrefix("Shared ·") ? id : example?.account?.displayName ?? "Unassigned · \(example?.walletLabel ?? "")"
        case .group: return UUID(uuidString: id).flatMap { groupNames[$0] } ?? "Former group"
        }
    }

    func counted(_ item: Payment, axis: SpendingAxis, id: String, period: Month? = nil) -> Paise {
        let amount = axis.value(item, in: period ?? month, paid: paidBasis)
        guard axis == .category else { return amount }
        return item.portions(amount).reduce(Paise(0)) { $0 + (catalog.root($1.key) == id ? $1.value : 0) }
    }

    func rows(_ axis: SpendingAxis) -> [SpendingRow] {
        func buckets(_ report: Month) -> [String: [Payment]] {
            var result: [String: [Payment]] = [:]
            for payment in report.purchases {
                if axis == .category {
                    for id in Set(payment.categoryKeys.map(catalog.root)) { result[id, default: []].append(payment) }
                } else if let id = key(payment, axis: axis) { result[id, default: []].append(payment) }
            }
            return result
        }
        let now = buckets(month)
        let before = buckets(previous)
        var keys = Set(now.keys).union(before.keys)
        if axis == .group { keys.formUnion(repaymentGroups) }
        return keys.map { id in
            let purchases = now[id] ?? []
            let earlier = before[id] ?? []
            return SpendingRow(id: id, title: title(id, axis: axis, example: purchases.first ?? earlier.first),
                               axis: axis, items: purchases, now: PurchaseStats(purchases, axis: axis, month: month, portion: { counted($0, axis: axis, id: id) }),
                               before: PurchaseStats(earlier, axis: axis, month: previous, portion: { counted($0, axis: axis, id: id, period: previous) }))
        }.filter { $0.now.total > 0 || $0.before.total > 0 || axis == .group }
        .sorted {
            if $0.now.total != $1.now.total { return $0.now.total > $1.now.total }
            return $0.title == $1.title ? $0.id < $1.id : $0.title < $1.title
        }
    }

    private var repaymentGroups: Set<String> {
        Set(activity.compactMap { item -> String? in
            guard item.kind == .settlement && !item.possibleDuplicate && (item.payer == 0 || item.receiver == 0)
            else { return nil }
            return item.groupID?.uuidString
        })
    }

    func activeRows(_ rows: [SpendingRow]) -> [SpendingRow] {
        guard rows.first?.axis == .group else { return rows.filter { $0.now.total > 0 } }
        let repayments = repaymentGroups
        return rows.filter { !$0.items.isEmpty || repayments.contains($0.id) }
    }

    func group(_ id: UUID) -> GroupMonth {
        GroupMonth(id: id, start: start, end: end, items: items, returns: month.returns)
    }

    func trend(for row: SpendingRow? = nil) -> [MonthPoint] {
        let calendar = Month.calendar
        let range = Self.offset(start, by: -5)
        var totals: [Date: Paise] = [:]
        for item in items where item.date >= range && item.date < end && item.kind == .purchase && !item.possibleDuplicate {
            if let row {
                if row.axis == .category {
                    if !item.categoryKeys.contains(where: { catalog.root($0) == row.id }) { continue }
                } else if key(item, axis: row.axis) != row.id { continue }
            }
            let date = calendar.dateInterval(of: .month, for: item.date)!.start
            totals[date, default: 0] += row.map { counted(item, axis: $0.axis, id: $0.id) } ?? month.cost(item)
        }
        return (-5...0).map { step in
            let date = Self.offset(start, by: step)
            return MonthPoint(id: date, label: Self.label(date, format: "MMM"),
                              amount: totals[date, default: 0], recorded: totals[date] != nil)
        }
    }
}
