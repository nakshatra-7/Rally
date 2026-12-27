import Foundation

/// Unpersisted, normalized fields extracted from one supported alert.
struct BankTransaction {
    let name: String
    let amount: Paise
    let date: Date
    let kind: Kind
    let category: String
    let method: String
    let wallet: String
    let payeeID: String
    var originalReference = ""
    var reference = ""
    var orderID = ""
    let recordedAt: Date
}
