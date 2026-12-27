import SwiftData
import Foundation
import CryptoKit

// Local workflow records are deliberately separate from posted money movements.
@Model final class WalletRecord {
    @Attribute(.unique) var id: UUID
    var kind: String
    var title: String
    var date: Date
    var owner: UUID?
    var paymentID: UUID?
    var value: Paise?
    var data: Data?
    var resolved = false
    var fingerprint: String?

    init(_ kind: String, _ title: String, date: Date = .now, owner: UUID? = nil,
         paymentID: UUID? = nil, value: Paise? = nil, data: Data? = nil) {
        id = UUID()
        self.kind = kind
        self.title = title
        self.date = date
        self.owner = owner
        self.paymentID = paymentID
        self.value = value
        self.data = data
    }

    static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.clean.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    var plan: MonthlyPlan? {
        guard kind == "plan", let data else { return nil }
        return try? JSONDecoder().decode(MonthlyPlan.self, from: data)
    }
    var snapshot: ClosedMonth? {
        guard kind == "closed", let data else { return nil }
        return try? JSONDecoder().decode(ClosedMonth.self, from: data)
    }
}

struct CategoryPart: Codable, Identifiable {
    var id = UUID()
    var key: String
    var amount: Paise
}

extension Payment {
    var parts: [CategoryPart] {
        guard let categoryData, let parts = try? JSONDecoder().decode([CategoryPart].self, from: categoryData) else { return [] }
        return parts
    }
    var categoryKeys: [String] { categoryData == nil ? [category] : parts.map(\.key) }

    func correct(_ field: String, _ old: String, _ new: String) {
        guard old != new else { return }
        let time = SpendingReport.label(.now, format: "d MMM yyyy HH:mm")
        corrections = (corrections ?? []) + ["\(time) · \(field)\n\(old.isEmpty ? "—" : old) → \(new.isEmpty ? "—" : new)"]
    }

    // Divide the net cost (or funded amount) in the same ratio as the gross basket.
    func portions(_ total: Paise) -> [String: Paise] {
        guard categoryData != nil, amount > 0 else { return [category: total] }
        var result: [String: Paise] = [:]
        var gross: Paise = 0
        var used: Paise = 0
        for part in parts {
            gross += part.amount
            let end = amount.dividingFullWidth(gross.multipliedFullWidth(by: total)).quotient
            result[part.key, default: 0] += end - used
            used = end
        }
        return result
    }

    func revise(name newName: String, amount newAmount: Paise, date newDate: Date, method newMethod: String,
                notes newNotes: String, tags newTags: [String], categories: [CategoryPart], expected: Paise?,
                items: [Payment]) throws {
        let linked = ReturnBook(items).returned(self)
        guard !newName.clean.isEmpty, newAmount > 0, newAmount <= 999999999999, newDate <= .now,
              (newAmount == amount || (freeToMatch && linked == 0 && !items.contains { $0.mergedIntoID == id })),
              newMethod == method || (account == nil && freeToMatch && payeeID.isEmpty) else {
            throw GroupError("Check the amount and date. Unlink related payments or edit a shared bill in its group first.")
        }
        guard expected == nil || (kind == .purchase && expected! > 0 && expected! <= newAmount && expected! <= (contributions?.first ?? newAmount)) else {
            throw GroupError("An expected return cannot exceed your payment.")
        }
        if kind == .purchase {
            guard !categories.isEmpty, categories.allSatisfy({ $0.amount > 0 }),
                  Set(categories.map(\.key)).count == categories.count,
                  categories.reduce(Paise(0), { $0 + $1.amount }) == newAmount else {
                throw GroupError("Choose distinct categories and allocate the full amount.")
            }
            func describe(_ parts: [CategoryPart]) -> String {
                parts.map { "\($0.key) \($0.amount.money)" }.joined(separator: ", ")
            }
            correct("Allocation", describe(parts.isEmpty ? [CategoryPart(key: category, amount: amount)] : parts), describe(categories))
            category = categories[0].key
            categoryData = categories.count > 1 ? try JSONEncoder().encode(categories) : nil
        }
        correct("Name", name, newName.clean)
        correct("Amount", amount.money, newAmount.money)
        correct("Date", date.formatted(), newDate.formatted())
        correct("Method", method, newMethod)
        correct("Note", notes ?? "", newNotes.clean)
        correct("Tags", (tags ?? []).joined(separator: ", "), newTags.joined(separator: ", "))
        correct("Expected refund", expectedRefund?.money ?? "", expected?.money ?? "")
        if newAmount != amount && recordedAt != nil && importedAmount == nil { importedAmount = amount }
        name = newName.clean
        amount = newAmount
        date = newDate
        method = newMethod
        notes = newNotes.clean
        tags = newTags
        expectedRefund = expected
        expectedSince = expected == nil ? nil : expectedSince ?? .now
    }
}

struct MonthlyPlan: Codable {
    var day: Int
    var category: String
    var payer: Int
    var recipe: BillRecipe?
    var recurring: Bool
    var reminder: Bool
}

extension WalletRecord {
    func due(_ month: Date) -> Date {
        let start = SpendingReport.start(of: month)
        let length = Month.calendar.range(of: .day, in: .month, for: start)!.count
        return Month.calendar.date(byAdding: .day, value: min(length, max(1, plan?.day ?? 1)) - 1, to: start)!
    }

    func matches(_ month: Date, items: [Payment], records: [WalletRecord]) -> [Payment] {
        guard let plan else { return [] }
        let taken = Set(records.filter { $0.kind == "occurrence" && $0.owner != id }.compactMap(\.paymentID))
        return items.filter {
            $0.kind == .purchase && !$0.possibleDuplicate && $0.mergedIntoID == nil && !taken.contains($0.id)
                && $0.groupID == owner && $0.payer == plan.payer
                && Month.calendar.isDate($0.date, equalTo: month, toGranularity: .month)
                && ($0.name.normalizedMerchant == title.normalizedMerchant || ($0.amount == value && $0.category == plan.category))
        }.sorted { abs($0.date.timeIntervalSince(due(month))) < abs($1.date.timeIntervalSince(due(month))) }
    }

    func occurrence(_ month: Date, items: [Payment], records: [WalletRecord]) -> WalletRecord? {
        records.first { record in
            record.kind == "occurrence" && record.owner == id &&
            Month.calendar.isDate(record.date, equalTo: month, toGranularity: .month) &&
            (record.paymentID == nil || items.contains { $0.id == record.paymentID && !$0.possibleDuplicate &&
                $0.kind == .purchase && $0.groupID == owner && Month.calendar.isDate($0.date, equalTo: month, toGranularity: .month) })
        }
    }

    @MainActor func resolve(_ month: Date, with item: Payment?, context: ModelContext) throws {
        let records = try context.fetch(FetchDescriptor<WalletRecord>())
        guard plan != nil, item == nil || (item!.kind == .purchase && item!.groupID == owner && !item!.possibleDuplicate &&
            Month.calendar.isDate(item!.date, equalTo: month, toGranularity: .month) &&
            !records.contains { $0.kind == "occurrence" && $0.owner != id && $0.paymentID == item?.id }) else {
            throw GroupError("Choose an unclaimed purchase in the same group and month.")
        }
        for prior in records where prior.kind == "occurrence" && prior.owner == id &&
            Month.calendar.isDate(prior.date, equalTo: month, toGranularity: .month) { context.delete(prior) }
        context.insert(WalletRecord("occurrence", item == nil ? "Skipped" : "Matched", date: due(month), owner: id, paymentID: item?.id))
    }
}

struct ClosedMonth: Codable {
    let frozen: Date
    let text: String
    let detailed: String
    let names: [String]
    let balances: [Paise]
    let ids: [UUID]
    let predecessor: UUID?
    let adjustments: [Paise]

    init(_ ledger: GroupLedger, catalog: CategoryCatalog, previous: WalletRecord?, adjustment: [Paise]) {
        frozen = .now
        names = ledger.group.members
        balances = ledger.members.map(\.closing)
        ids = ledger.entries.map(\.id)
        predecessor = previous?.id
        adjustments = adjustment
        let stamp = SpendingReport.label(frozen, format: "d MMM yyyy HH:mm")
        var foot = "\nFinalized \(stamp) IST"
        if let previous {
            for i in adjustment.indices where adjustment[i] != 0 {
                let name = i == 0 ? ledger.group.shareName ?? "Me" : ledger.group.members[i]
                foot += "\n\(name) · correction since \(SpendingReport.label(previous.date)) \(adjustment[i].money)"
            }
        }
        text = ledger.summary(catalog: catalog, detailed: false) + foot
        detailed = ledger.summary(catalog: catalog, detailed: true) + foot
    }

    static func adjustments(_ previous: WalletRecord?, group: SplitGroup, payments: [Payment]) -> [Paise] {
        guard let previous, let saved = previous.snapshot else { return [] }
        let updated = GroupLedger(group, payments: payments, month: previous.date)
        return group.members.indices.map { i in
            updated.members[i].closing - (saved.balances.indices.contains(i) ? saved.balances[i] : 0)
        }
    }

    @MainActor static func freeze(_ group: SplitGroup, month: Date, catalog: CategoryCatalog, context: ModelContext) throws {
        let start = SpendingReport.start(of: month)
        let entries = try context.fetch(FetchDescriptor<WalletRecord>())
        let prior = entries.filter { $0.kind == "closed" && $0.owner == group.id }.max { $0.date < $1.date }
        guard start <= Date.now, prior == nil || prior!.date < start else {
            throw GroupError("That period is already closed. Choose a later month.")
        }
        let payments = try context.fetch(FetchDescriptor<Payment>())
        if entries.contains(where: { $0.owner == group.id && $0.plan?.recurring == true && !$0.resolved &&
            SpendingReport.start(of: $0.date) <= start && $0.occurrence(start, items: payments, records: entries) == nil }) {
            throw GroupError("Record, match or skip missing bills before finalizing.")
        }
        let ledger = GroupLedger(group, payments: payments, month: start)
        let adjustment = adjustments(prior, group: group, payments: payments)
        let snapshot = ClosedMonth(ledger, catalog: catalog, previous: prior, adjustment: adjustment)
        let record = WalletRecord("closed", group.name, date: start, owner: group.id, data: try JSONEncoder().encode(snapshot))
        try Ledger.save(context) { context.insert(record) }
    }
}
