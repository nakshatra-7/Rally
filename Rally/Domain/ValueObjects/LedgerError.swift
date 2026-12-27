import Foundation

enum LedgerError: LocalizedError {
    case unsupported, unavailable, invalid
    var errorDescription: String? {
        switch self {
        case .unsupported: "Couldn’t identify a completed INR transaction. Check the alert or add it manually."
        case .unavailable: "Couldn’t open the local ledger."
        case .invalid: "Check the payment amount and participants."
        }
    }
}
