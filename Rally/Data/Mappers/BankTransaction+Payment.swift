import Foundation

extension BankTransaction {
    func makePayment() -> Payment {
        let item = Payment(name, amount, date: date, kind: kind, category: category,
                           method: method, wallet: wallet, payeeID: payeeID)
        item.originalReference = originalReference
        item.reference = reference
        item.orderID = orderID
        item.alertType = kind.rawValue
        item.recordedAt = recordedAt
        return item
    }
}
