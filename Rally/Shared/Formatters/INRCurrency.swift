import Foundation

extension Int64 {
    var money: String {
        (Decimal(self) / 100).formatted(.currency(code: "INR").locale(Locale(identifier: "en_IN"))
            .precision(.fractionLength(self % 100 == 0 ? 0 : 2)))
    }

    var entry: String {
        NSDecimalNumber(decimal: Decimal(self) / 100).stringValue
    }
}
