import Foundation

/// Fields required to allocate returns without knowledge of a database or account object.
protocol RefundablePayment {
    var id: UUID { get }
    var kind: Kind { get }
    var originalID: UUID? { get }
    var possibleDuplicate: Bool { get }
    var amount: Paise { get }
    var payer: Int { get }
    var shares: [Paise] { get }
    var contributions: [Paise]? { get }
    var needsAttention: Bool { get }
}

// Recompute from links, so a late return or an unlink also updates the original month.
struct ReturnBook {
    private var totals: [UUID: Paise] = [:]

    init<P: RefundablePayment>(_ items: [P]) {
        for item in items where item.kind.isReturn && !item.possibleDuplicate {
            if let id = item.originalID { totals[id, default: 0] += item.amount }
        }
    }

    func returned(_ item: some RefundablePayment) -> Paise { totals[item.id, default: 0] }
    func outstanding(_ item: some RefundablePayment) -> Paise { max(0, item.amount - returned(item)) }

    // Scale cumulative boundaries in integer paise. The unshared portion comes last.
    // Full-width multiplication also covers purchases near the input limit.
    func shares(_ item: some RefundablePayment) -> [Paise] {
        guard returned(item) > 0, item.amount > 0 else { return item.shares }
        let remaining = outstanding(item)
        var gross: Paise = 0
        var net: Paise = 0
        return item.shares.map { share in
            gross += share
            let boundary = item.amount.dividingFullWidth(gross.multipliedFullWidth(by: remaining)).quotient
            defer { net = boundary }
            return boundary - net
        }
    }

    // A linked credit came back to the owner's wallet. Other contributors' cash stays paid.
    func funding(_ item: some RefundablePayment, shares: [Paise]) -> [Paise] {
        if var paid = item.contributions, !paid.isEmpty {
            paid[0] -= returned(item)
            return paid
        }
        var paid = Array(repeating: Paise(0), count: max(shares.count, item.payer + 1))
        paid[item.payer] = shares.reduce(0, +)
        return paid
    }

    func needsReview(_ item: some RefundablePayment) -> Bool {
        item.needsAttention && (item.kind != .purchase || outstanding(item) > 0)
    }

    func cost(_ item: some RefundablePayment) -> Paise {
        guard item.kind == .purchase, !item.possibleDuplicate else { return 0 }
        let parts = shares(item)
        return (item.payer == 0 ? outstanding(item) - parts.reduce(0, +) : 0) + (parts.first ?? 0)
    }
}
