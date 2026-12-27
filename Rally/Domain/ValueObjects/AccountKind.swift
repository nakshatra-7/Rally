import Foundation

enum AccountKind: String, CaseIterable {
    case credit = "Credit card"
    case debit = "Debit card"
    case bank = "Bank account"
    case cash = "Cash"

    var symbol: String {
        switch self {
        case .credit: "creditcard.fill"
        case .debit: "creditcard"
        case .bank: "building.columns.fill"
        case .cash: "banknote.fill"
        }
    }

    func supports(_ method: String) -> Bool {
        switch method {
        case "UPI": self == .bank || self == .credit
        case "Bank": self == .bank
        case "Card": self == .credit || self == .debit
        case "Cash": self == .cash
        default: true
        }
    }
}
