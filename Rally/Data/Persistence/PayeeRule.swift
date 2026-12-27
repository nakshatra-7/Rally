import Foundation
import SwiftData

@Model final class PayeeRule {
    @Attribute(.unique) var address: String
    var category: String
    var own: Bool
    var ownerAccountID: UUID?
    init(address: String, category: String, own: Bool) {
        self.address = address
        self.category = category
        self.own = own
    }
}

extension PayeeRule {
    var matchKind: RuleKind { address.hasPrefix("merchant:") ? .merchant : .upi }
    var matchText: String { matchKind == .merchant ? String(address.dropFirst("merchant:".count)) : address }
}

extension Payment {
    var ruleKey: String {
        payeeID.isEmpty ? RuleKind.merchant.key(name) : RuleKind.upi.key(payeeID)
    }

    func matchesRule(_ key: String) -> Bool {
        kind == .purchase && categoryData == nil && !possibleDuplicate && ruleKey == key
    }
}
