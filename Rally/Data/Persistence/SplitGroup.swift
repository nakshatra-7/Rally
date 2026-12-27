import Foundation
import SwiftData

@Model final class SplitGroup {
    @Attribute(.unique) var id: UUID
    var name: String
    // The owner is always member zero. Preserve the order for historical allocations.
    var members: [String]
    var inactive: [Int]?
    var shareName: String?
    var directPayments = false
    var archived = false
    init(name: String, others: [String]) {
        id = UUID()
        self.name = name
        members = ["You"] + others
    }

    func balances(_ payments: [Payment]) -> [Paise] {
        let returns = ReturnBook(payments)
        var net = Array(repeating: Paise(0), count: members.count)
        for item in payments where item.groupID == id && !item.possibleDuplicate && item.mergedIntoID == nil {
            if item.kind == .settlement, let receiver = item.receiver {
                net[item.payer] += item.amount
                net[receiver] -= item.amount
            } else if item.kind == .purchase {
                let shares = returns.shares(item)
                for (i, value) in returns.funding(item, shares: shares).enumerated() { net[i] += value }
                for index in shares.indices { net[index] -= shares[index] }
            }
        }
        return net
    }
}
