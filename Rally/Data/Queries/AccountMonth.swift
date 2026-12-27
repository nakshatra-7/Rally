import Foundation

struct WalletMonth {
    let items: [Payment]
    let purchases: Paise
    let refunds: Paise

    init(_ account: WalletAccount, date: Date, payments: [Payment]) {
        let range = Month.calendar.dateInterval(of: .month, for: date)!
        items = payments.filter {
            $0.mergedIntoID == nil && $0.account?.id == account.id && $0.date >= range.start && $0.date < range.end
        }
        purchases = items.reduce(0) { $0 + $1.funded }
        refunds = items.filter { $0.kind.isReturn && !$0.possibleDuplicate }.reduce(0) { $0 + $1.amount }
    }
}
