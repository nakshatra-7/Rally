import Foundation

@MainActor struct RecordTransaction {
    let repository: any TransactionRepository

    func callAsFunction(_ text: String, source: String) throws -> CaptureOutcome {
        let item: BankTransaction
        do { item = try BankAlert.parse(text) }
        catch {
            guard text.matches(#"(?:₹|\bINR\b|\bRs\.?)"#),
                  text.matches(#"\b(card|upi|account|a/c|transaction|payment|refund|debit|credit|debited|credited|spent|paid|transferred)\b"#),
                  !text.matches(#"\b(otp|one.time password|verification code|password|pin|cvv)\b"#)
            else { throw error }
            try repository.holdForReview(text, source: source)
            return .unconfirmed
        }
        // A persistence failure must propagate, never become an unparsed alert.
        return try repository.record(item, text: text, source: source)
    }
}
