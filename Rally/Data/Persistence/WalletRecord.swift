import Foundation
import SwiftData
import CryptoKit

// Local workflow records are deliberately separate from posted money movements.
@Model final class WalletRecord {
    @Attribute(.unique) var id: UUID
    var kind: String
    var title: String
    var date: Date
    var owner: UUID?
    var paymentID: UUID?
    var value: Paise?
    var data: Data?
    var resolved = false
    var fingerprint: String?

    init(_ kind: String, _ title: String, date: Date = .now, owner: UUID? = nil,
         paymentID: UUID? = nil, value: Paise? = nil, data: Data? = nil) {
        id = UUID()
        self.kind = kind
        self.title = title
        self.date = date
        self.owner = owner
        self.paymentID = paymentID
        self.value = value
        self.data = data
    }

    static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.clean.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    var plan: MonthlyPlan? {
        guard kind == "plan", let data else { return nil }
        return try? JSONDecoder().decode(MonthlyPlan.self, from: data)
    }
    var snapshot: ClosedMonth? {
        guard kind == "closed", let data else { return nil }
        return try? JSONDecoder().decode(ClosedMonth.self, from: data)
    }
}
