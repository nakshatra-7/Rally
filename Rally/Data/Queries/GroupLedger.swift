import Foundation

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
        direct = Split.directPlan(debts)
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
