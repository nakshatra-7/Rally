import Foundation

enum Kind: String, CaseIterable {
    case purchase = "Purchase"
    case transfer = "Self-transfer"
    case cardBill = "Card bill payment"
    case credit = "Incoming payment"
    case refund = "Refund"
    case reversal = "Reversal"
    case unclear = "Purpose unknown"
    case settlement = "Group repayment"

    var isReturn: Bool { self == .refund || self == .reversal }
}
