import Foundation

struct Month {
    static var calendar: Calendar { ReportingCalendar.calendar }
    let purchases: [Payment]
    let returns: ReturnBook
    let name: String

    init(_ date: Date, _ items: [Payment]) {
        let period = Self.calendar.dateInterval(of: .month, for: date)!
        purchases = items.filter {
            $0.date >= period.start && $0.date < period.end && $0.kind == .purchase && !$0.possibleDuplicate
        }
        returns = ReturnBook(items)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_IN")
        formatter.timeZone = Self.calendar.timeZone
        formatter.dateFormat = "MMMM yyyy"
        name = formatter.string(from: date)
    }
    func cost(_ item: Payment) -> Paise { returns.cost(item) }
    var spent: Paise { purchases.reduce(0) { $0 + cost($1) } }
    var paid: Paise { purchases.reduce(0) { $0 + $1.funded } }
    var categories: [String: Paise] {
        purchases.reduce(into: [:]) { result, payment in
            for (key, amount) in payment.portions(cost(payment)) { result[key, default: 0] += amount }
        }
    }
}
