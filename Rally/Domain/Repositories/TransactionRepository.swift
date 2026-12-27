import Foundation

enum CaptureOutcome {
    case recorded(duplicate: Bool, needsReview: Bool)
    case existing
    case unconfirmed

    var message: String {
        switch self {
        case .recorded(let duplicate, _): duplicate ? "Saved for review" : "Recorded"
        case .existing: "Already recorded"
        case .unconfirmed: "Couldn’t confirm a payment. Check the alert in Review."
        }
    }
}

@MainActor protocol TransactionRepository {
    func holdForReview(_ text: String, source: String) throws
    func record(_ transaction: BankTransaction, text: String, source: String) throws -> CaptureOutcome
}
