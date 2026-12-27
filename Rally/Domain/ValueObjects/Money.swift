import Foundation

typealias Paise = Int64

extension Int64 {
    static func parse(_ text: String) -> Paise? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.wholeMatch(of: /[0-9]{1,10}(?:\.[0-9]{1,2})?/) != nil,
              let value = Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX")),
              value > 0 else { return nil }
        return NSDecimalNumber(decimal: value * 100).int64Value
    }
}
