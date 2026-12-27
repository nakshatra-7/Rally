import Foundation
import SwiftData

struct GroupError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

struct MemberBalance {
    var opening: Paise = 0
    var paid: Paise = 0
    var share: Paise = 0
    var sent: Paise = 0
    var received: Paise = 0
    var closing: Paise { opening + paid - share + sent - received }
}

struct GroupLedger {
    let group: SplitGroup
    let month: Date?
    let members: [MemberBalance]
    let entries: [Payment]
    let returns: ReturnBook
    let direct: [Transfer]
    private let billDebts: [[Paise]]
    let simplified: [Transfer]
    var plan: [Transfer] { group.directPayments ? direct : simplified }
    var total: Paise { members.reduce(0) { $0 + $1.share } }

    init(_ group: SplitGroup, payments: [Payment], month: Date? = nil) {
        self.group = group
        self.month = month
        let start = month.map(SpendingReport.start) ?? .distantPast
        let end = month.map { SpendingReport.offset($0, by: 1) } ?? .distantFuture
        let returns = ReturnBook(payments)
        self.returns = returns
        var people = group.members.map { _ in MemberBalance() }
        var debts = Array(repeating: Array(repeating: Paise(0), count: people.count), count: people.count)
        var billDebts = debts
        var entries: [Payment] = []
        for item in payments where item.groupID == group.id && item.date < end &&
            !item.possibleDuplicate && item.mergedIntoID == nil {
            let prior = item.date < start
            if item.kind == .settlement, let to = item.receiver {
                let from = item.payer
                if prior {
                    people[from].opening += item.amount
                    people[to].opening -= item.amount
                } else {
                    people[from].sent += item.amount
                    people[to].received += item.amount
                }
                debts[from][to] -= item.amount
                debts[to][from] += item.amount
            } else if item.kind == .purchase {
                let shares = returns.shares(item)
                let paid = returns.funding(item, shares: shares)
                var changes = Array(repeating: Paise(0), count: people.count)
                for i in people.indices {
                    let contribution = paid.indices.contains(i) ? paid[i] : 0
                    let share = shares.indices.contains(i) ? shares[i] : 0
                    changes[i] = contribution - share
                    if prior { people[i].opening += changes[i] }
                    else {
                        people[i].paid += contribution
                        people[i].share += share
                    }
                }
                // Cover each contributor's own share first, then match this bill's shortfalls.
                for transfer in Split.settle(changes) {
                    billDebts[transfer.from][transfer.to] += transfer.amount
                    debts[transfer.from][transfer.to] += transfer.amount
                    debts[transfer.to][transfer.from] -= transfer.amount
                }
            } else { continue }
            if !prior { entries.append(item) }
        }
        self.entries = entries.sorted { $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date > $1.date }
        self.billDebts = billDebts
        members = people
        simplified = Split.settle(people.map(\.closing))
        direct = Self.directPlan(debts)
    }

    // A simplified repayment across a chain can leave a closed loop of pairwise debts.
    // Cancel only the common amount around each loop. Nobody's balance changes.
    private static func directPlan(_ matrix: [[Paise]]) -> [Transfer] {
        var edges = matrix
        func findLoop() -> [Int]? {
            var done = Set<Int>()
            var path: [Int] = []
            func visit(_ i: Int) -> [Int]? {
                if let n = path.firstIndex(of: i) { return Array(path[n...]) + [i] }
                guard !done.contains(i) else { return nil }
                path.append(i)
                for j in edges.indices where edges[i][j] > 0 {
                    if let cycle = visit(j) { return cycle }
                }
                path.removeLast()
                done.insert(i)
                return nil
            }
            for i in edges.indices {
                if let loop = visit(i) { return loop }
            }
            return nil
        }
        while let loop = findLoop() {
            let pairs = zip(loop, loop.dropFirst())
            let reduction = pairs.map { edges[$0][$1] }.min()!
            for (from, to) in pairs {
                edges[from][to] -= reduction
                edges[to][from] += reduction
            }
        }
        var result: [Transfer] = []
        for i in edges.indices {
            for j in edges.indices where edges[i][j] > 0 {
                result.append(Transfer(from: i, to: j, amount: edges[i][j]))
            }
        }
        return result
    }

    func limit(from: Int, to: Int) -> Paise {
        guard members.indices.contains(from), members.indices.contains(to), from != to else { return 0 }
        if group.directPayments { return direct.first { $0.from == from && $0.to == to }?.amount ?? 0 }
        return max(0, min(-members[from].closing, members[to].closing))
    }

    func explanation(from: Int, to: Int) -> [String] {
        let sender = group.members[from]
        let recipient = group.members[to]
        let limit = limit(from: from, to: to)
        if !group.directPayments {
            let due = abs(members[from].closing)
            let credit = abs(members[to].closing)
            return [
                "\(sender) · \(due.money) to pay across all bills.",
                "\(recipient) · \(credit.money) to receive across all bills.",
                "The smaller balance caps this payment at \(limit.money). The suggested plan uses each person’s remaining balance after earlier steps."
            ]
        }
        let owed = billDebts[from][to]
        let reverse = billDebts[to][from]
        var paid: Paise = 0
        for payment in entries where payment.kind == .settlement {
            if payment.payer == from && payment.receiver == to { paid += payment.amount }
            if payment.payer == to && payment.receiver == from { paid -= payment.amount }
        }
        let loops = owed - reverse - paid - limit
        var lines = ["\(sender) → \(recipient) from bills · \(owed.money)",
                     "\(recipient) → \(sender) from bills · \(reverse.money)"]
        if paid != 0 {
            let direction = paid > 0 ? "\(sender) → \(recipient)" : "\(recipient) → \(sender)"
            lines.append("Already repaid, net · \(direction) \(abs(paid).money)")
        }
        if loops > 0 { lines.append("Cancelled through other members · \(loops.money)") }
        lines.append("Remaining · \(limit.money)")
        return lines
    }

    func summary(catalog: CategoryCatalog, detailed: Bool) -> String {
        let names = group.members.indices.map { $0 == 0 ? group.shareName ?? "Me" : group.members[$0] }
        let period = month.map { SpendingReport.label($0) } ?? "All activity"
        var lines = [group.name + " · " + period, "Shared bills \(total.money)", "", "Balances"]
        for (i, value) in members.enumerated() {
            let balance = value.closing == 0 ? "even" :
                "\(value.closing > 0 ? "gets" : "owes") \(abs(value.closing).money)"
            lines.append("\(names[i]) · \(balance)")
            if detailed {
                lines.append("Opening \(value.opening.money) · Paid \(value.paid.money) · Share \(value.share.money) · Sent \(value.sent.money) · Received \(value.received.money)")
            }
        }
        lines.append("")
        lines.append(plan.isEmpty ? "Settled" : (group.directPayments ? "Direct payments" : "Simplified payments"))
        for step in plan {
            lines.append("\(names[step.from]) → \(names[step.to])  \(step.amount.money)")
        }
        if detailed {
            lines += ["", "Bills and repayments"]
            for item in entries.reversed() {
                let date = SpendingReport.label(item.date, format: "d MMM yyyy")
                if let to = item.receiver {
                    lines.append("\(date) · \(names[item.payer]) repaid \(names[to]) \(item.amount.money)")
                } else {
                    let parts = returns.shares(item)
                    let paid = returns.funding(item, shares: parts)
                    let label = item.method == "Group" && !item.name.contains("@") ? item.name : catalog.title(item.category)
                    lines.append("\(date) · \(label) · \(parts.reduce(0, +).money)")
                    for (title, values) in [("Paid", paid), ("Shares", parts)] {
                        let amounts = values.indices.filter { values[$0] > 0 }.map { "\(names[$0]) \(values[$0].money)" }
                        if !amounts.isEmpty { lines.append(([title] + amounts).joined(separator: " · ")) }
                    }
                }
            }
        }
        if month != nil { lines.append("Closing balances include earlier activity. Later repayments may have changed them.") }
        return lines.joined(separator: "\n")
    }
}

extension SplitGroup {
    func isActive(_ index: Int) -> Bool { !(inactive ?? []).contains(index) }

    @MainActor func record(_ transfer: Transfer, on date: Date, note: String, in context: ModelContext) throws {
        let items = try context.fetch(FetchDescriptor<Payment>())
        let ledger = GroupLedger(self, payments: items)
        guard !archived, transfer.amount > 0, date <= .now, transfer.amount <= ledger.limit(from: transfer.from, to: transfer.to) else {
            throw GroupError("The open balance has changed. Check the amount and participants.")
        }
        let item = Payment("\(members[transfer.from]) → \(members[transfer.to])", transfer.amount,
                           date: date, kind: .settlement, method: "Group")
        item.groupID = id
        item.payer = transfer.from
        item.receiver = transfer.to
        item.groupNote = note.clean.isEmpty ? nil : note.clean
        try Ledger.save(context) { context.insert(item) }
    }
}

enum AllocationMode: String, CaseIterable, Codable {
    case equal = "Equal"
    case exact = "Exact amounts"
    case percent = "Percentages"
    case weights = "Weights"
    case items = "By item"
}

struct BillLine: Identifiable, Codable {
    var id = UUID()
    var name = ""
    var amount = ""
    var participants: [Int]
}

struct BillRecipe: Codable {
    var mode: AllocationMode = .equal
    var inputs: [String]
    var lines: [BillLine] = []

    static func parseAmounts(_ inputs: [String]) -> [Paise]? {
        let amounts = inputs.map { value -> Paise in
            let text = value.clean
            if text.isEmpty || text.matches(#"^0+(?:\.0{1,2})?$"#) { return 0 }
            return Paise.parse(text) ?? -1
        }
        return amounts.contains(-1) ? nil : amounts
    }

    func split(_ total: Paise) -> [Paise]? {
        guard total > 0, !inputs.isEmpty else { return nil }
        switch mode {
        case .equal:
            return Split.divide(total, weights: inputs.map { $0 == "1" ? 1 : 0 })
        case .exact, .percent:
            guard let amounts = Self.parseAmounts(inputs) else { return nil }
            if mode == .exact { return amounts.reduce(0, +) == total ? amounts : nil }
            guard amounts.reduce(0, +) == 10000 else { return nil }
            return Split.divide(total, weights: amounts)
        case .weights:
            let weights = inputs.map { $0.clean.isEmpty ? 0 : Int64($0.clean) ?? -1 }
            return Split.divide(total, weights: weights)
        case .items:
            var result = Array(repeating: Paise(0), count: inputs.count)
            var sum: Paise = 0
            for line in lines {
                guard !line.name.clean.isEmpty, let value = Paise.parse(line.amount),
                      let shares = Split.divide(value, weights: inputs.indices.map { line.participants.contains($0) ? 1 : 0 })
                else { return nil }
                for i in shares.indices { result[i] += shares[i] }
                sum += value
            }
            return sum == total ? result : nil
        }
    }
}


struct BillDraft {
    let group: SplitGroup
    let payment: Payment?
    var name: String
    var amount: String
    var date: Date
    var category: String
    var payer: Int
    var account: WalletAccount?
    var recipe: BillRecipe
    var contributions: [String]

    init(group: SplitGroup, payment: Payment? = nil) {
        self.group = group
        self.payment = payment
        let editing = payment?.groupID != nil
        name = payment?.name ?? ""
        amount = editing ? payment?.shared.entry ?? "" : payment?.amount.entry ?? ""
        date = payment?.date ?? .now
        category = payment?.category ?? Category.unknown
        payer = payment?.contributions == nil ? payment?.payer ?? 0 : -1
        account = payment?.account
        let paid = payment?.contributions ?? []
        contributions = group.members.indices.map { paid.indices.contains($0) ? paid[$0].entry : "" }
        if let data = payment?.splitRecipe, var saved = try? JSONDecoder().decode(BillRecipe.self, from: data),
           saved.inputs.count <= group.members.count {
            saved.inputs += Array(repeating: "", count: group.members.count - saved.inputs.count)
            recipe = saved
        } else if let payment, editing {
            recipe = BillRecipe(mode: .exact, inputs: group.members.indices.map {
                payment.shares.indices.contains($0) ? payment.shares[$0].entry : ""
            })
        } else {
            recipe = BillRecipe(inputs: group.members.indices.map { group.isActive($0) ? "1" : "0" })
        }
    }

    var manual: Bool { payment == nil || payment?.method == "Group" }
    var eligible: [Int] {
        group.members.indices.filter { index in
            if group.isActive(index) { return true }
            guard let payment, payment.groupID != nil else { return false }
            if payment.payer == index || (payment.shares.indices.contains(index) && payment.shares[index] > 0) { return true }
            if let paid = payment.contributions, paid.indices.contains(index) { return paid[index] > 0 }
            return false
        }
    }
    var total: Paise? { Paise.parse(amount) }
    var shares: [Paise]? { total.flatMap(recipe.split) }
    var paid: [Paise]? {
        guard let total else { return nil }
        if payer == -1 {
            guard manual, let amounts = BillRecipe.parseAmounts(contributions),
                  amounts.count == group.members.count, amounts.filter({ $0 > 0 }).count >= 2,
                  amounts.reduce(0, +) == total else { return nil }
            return amounts
        }
        guard eligible.contains(payer), manual || payer == 0 else { return nil }
        return group.members.indices.map { $0 == payer ? total : 0 }
    }

    mutating func choose(_ mode: AllocationMode) {
        recipe.mode = mode
        let participants = eligible
        let on = mode == .equal || mode == .weights
        recipe.inputs = group.members.indices.map { on && participants.contains($0) ? "1" : "" }
        if mode == .items && recipe.lines.isEmpty { recipe.lines = [BillLine(participants: participants)] }
    }

    var warning: String? {
        guard let total else { return "Enter a shared amount." }
        if !manual, let payment, total > payment.amount { return "The shared amount exceeds this payment." }
        if name.clean.isEmpty { return "Enter a bill name." }
        guard paid != nil else {
            if let entered = BillRecipe.parseAmounts(contributions) {
                let left = total - entered.reduce(0, +)
                if left != 0 { return "Contributions are \(abs(left).money) \(left > 0 ? "short" : "over")." }
            }
            return "Enter contributions from at least two people."
        }
        guard shares != nil else {
            switch recipe.mode {
            case .equal: return "Choose at least one participant."
            case .weights: return "Use whole weights from 0 to 10,000. Give at least one person a share."
            case .items: return "Name each item, select its participants and match the bill total."
            case .exact, .percent:
                guard let values = BillRecipe.parseAmounts(recipe.inputs) else { return "Use up to two decimal places." }
                let left = (recipe.mode == .percent ? 10000 : total) - values.reduce(0, +)
                let label = recipe.mode == .percent ? abs(left).entry + "%" : abs(left).money
                return left > 0 ? "\(label) still to allocate." : "\(label) over the total."
            }
        }
        return nil
    }

    @MainActor func save(in context: ModelContext, plan: WalletRecord? = nil, period: Date? = nil) throws {
        guard warning == nil, let shares, let paid, let total, let first = paid.firstIndex(where: { $0 > 0 }),
              shares.count == group.members.count, !group.archived else {
            throw GroupError(warning ?? "The group changed. Reopen the bill.")
        }
        let bill = payment ?? Payment(name.clean, total, date: date, category: category, method: "Group")
        guard bill.kind == .purchase, !bill.possibleDuplicate, bill.peerID == nil,
              bill.groupID == nil || bill.groupID == group.id else { throw GroupError("This purchase is already assigned.") }
        if manual && bill.categoryData != nil && total != bill.amount {
            throw GroupError("Remove the category allocation before changing this bill total.")
        }
        let book = ReturnBook(try context.fetch(FetchDescriptor<Payment>()))
        if book.returned(bill) > 0 && manual &&
            (total != bill.amount || paid != originalFunding(bill)) {
            throw GroupError("Unlink the return before changing the total or who paid.")
        }
        try Ledger.save(context) {
            if payment == nil { context.insert(bill) }
            else { bill.correct("Group shares", bill.shares.map(\.money).joined(separator: ", "), shares.map(\.money).joined(separator: ", ")) }
            if manual {
                bill.name = name.clean
                bill.date = date
                bill.amount = total
                bill.category = category
                if category == Category.unknown && payment == nil { try Ledger.classify(bill, in: context) }
                bill.account = paid[0] > 0 ? account : nil
            }
            bill.payer = first
            bill.contributions = payer == -1 ? paid : nil
            bill.shares = shares
            bill.groupID = group.id
            bill.splitRecipe = try JSONEncoder().encode(recipe)
            if let plan, let period, plan.plan?.recurring == true {
                try plan.resolve(period, with: bill, context: context)
            }
        }
    }

    private func originalFunding(_ bill: Payment) -> [Paise] {
        let original = bill.contributions ?? group.members.indices.map { $0 == bill.payer ? bill.shared : 0 }
        return group.members.indices.map { original.indices.contains($0) ? original[$0] : 0 }
    }
}
