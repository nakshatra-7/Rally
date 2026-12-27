import Foundation
import SwiftData

@Model final class Payment {
    @Attribute(.unique) var id: UUID
    var date: Date
    var recordedAt: Date?
    var name: String
    var amount: Paise
    var category: String
    var type: String
    var method: String
    var wallet: String
    var account: WalletAccount?
    var payeeID: String
    var reference: String = ""
    var source: String = "Manual"
    var possibleDuplicate = false
    var groupID: UUID?
    var payer = 0
    var shares: [Paise] = []
    // Existing single-payer bills continue to use payer. Contributions are shared amounts only.
    var contributions: [Paise]?
    var splitRecipe: Data?
    var groupNote: String?
    var receiver: Int?
    var originalID: UUID?
    var originalReference: String = ""
    var orderID: String = ""
    var alertType: String?
    var previousType: String?
    var peerID: UUID?
    var mergedIntoID: UUID?
    var skipMatching = false
    var reviewedCredit = false
    var notes: String?
    var tags: [String]?
    var categoryData: Data?
    var expectedRefund: Paise?
    var expectedSince: Date?
    var importedAmount: Paise?
    var cardCounterpart: String?
    var corrections: [String]?

    init(_ name: String, _ amount: Paise, date: Date = .now, kind: Kind = .purchase,
         category: String = Category.unknown, method: String = "UPI", wallet: String = "", payeeID: String = "") {
        id = UUID()
        self.date = date
        self.name = name
        self.amount = amount
        self.category = category
        type = kind.rawValue
        self.method = method
        self.wallet = wallet
        self.payeeID = payeeID.lowercased()
    }

    var kind: Kind {
        get { Kind(rawValue: type) ?? .unclear }
        set { type = newValue.rawValue }
    }

    var shared: Paise { shares.reduce(0, +) }
    var personal: Paise {
        guard kind == .purchase, !possibleDuplicate else { return 0 }
        return (payer == 0 ? amount - shared : 0) + (shares.first ?? 0)
    }
    var funded: Paise {
        guard kind == .purchase, !possibleDuplicate else { return 0 }
        return contributions?.first ?? (payer == 0 ? amount : 0)
    }
    var walletLabel: String { account?.displayName ?? (wallet.isEmpty ? method : wallet) }
    var canAssignWallet: Bool { mergedIntoID == nil && peerID == nil && payer == 0 && kind != .settlement }
    var label: String { possibleDuplicate ? "Possible duplicate" : kind == .purchase ? (categoryData == nil ? category : "Mixed purchase") : type }
    var needsAttention: Bool {
        guard mergedIntoID == nil else { return false }
        return possibleDuplicate || kind == .unclear || (kind == .purchase && categoryKeys.contains(Category.unknown))
            || (kind.isReturn && originalID == nil) || (kind == .credit && !reviewedCredit)
    }
}
