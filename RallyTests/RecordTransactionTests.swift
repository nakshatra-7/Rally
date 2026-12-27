import XCTest
@testable import Wallet

final class RecordTransactionTests: XCTestCase {
    @MainActor private final class Repository: TransactionRepository {
        var held = 0
        var records = [BankTransaction]()
        var fail = false

        func holdForReview(_ text: String, source: String) throws { held += 1 }

        func record(_ transaction: BankTransaction, text: String, source: String) throws -> CaptureOutcome {
            if fail { throw LedgerError.unavailable }
            records.append(transaction)
            return .recorded(duplicate: false, needsReview: transaction.category == Category.unknown)
        }
    }

    @MainActor func testUnknownPayeeRecordsImmediatelyAndOTPIsRejected() async throws {
        let repository = Repository()
        let capture = RecordTransaction(repository: repository)
        let result = try capture("INR 125 debited from A/C XX1234 to shop@upi Ref 12345678", source: "SMS")
        guard case .recorded(false, true) = result else { return XCTFail("Expected one purchase requiring review") }
        XCTAssertEqual(repository.records.first?.category, Category.unknown)
        XCTAssertEqual(repository.records.first?.payeeID, "shop@upi")
        XCTAssertThrowsError(try capture("OTP 987654 for INR 200 card payment", source: "SMS"))
        XCTAssertEqual(repository.records.count, 1)
        XCTAssertEqual(repository.held, 0)
    }

    @MainActor func testFailedSaveDoesNotBecomeUnparsedAlert() async throws {
        let repository = Repository()
        let capture = RecordTransaction(repository: repository)
        repository.fail = true
        XCTAssertThrowsError(try capture("INR 25 spent at Blinkit Ref 987654", source: "SMS")) {
            guard case LedgerError.unavailable = $0 else { return XCTFail("Expected a persistence error") }
        }
        XCTAssertEqual(repository.held, 0)
        _ = try capture("INR 700 card transaction pending", source: "Email")
        XCTAssertEqual(repository.held, 1)
    }
}
