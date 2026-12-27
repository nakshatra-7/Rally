import Foundation

struct HomeViewModel {
    let payments: [Payment]
    let events: [WalletRecord]
    let month: Month
    let owed: Paise
    let owing: Paise
    let pending: [Payment]
    let due: Int
    let unconfirmed: Int
    let summaryDate: Date

    init(payments: [Payment], groups: [SplitGroup], events: [WalletRecord], now: Date = .now) {
        self.payments = payments
        self.events = events
        month = Month(now, payments)
        let balances = groups.map { $0.balances(payments)[0] }
        owed = balances.filter { $0 > 0 }.reduce(0, +)
        owing = -balances.filter { $0 < 0 }.reduce(0, +)
        pending = payments.filter(ReturnBook(payments).needsReview)
        unconfirmed = events.filter { $0.kind == "unparsed" && !$0.resolved }.count
        due = events.filter { $0.plan?.recurring == true && !$0.resolved && $0.due(now) <= now &&
            $0.occurrence(now, items: payments, records: events) == nil }.count
        let start = SpendingReport.start(of: now)
        let last = SpendingReport.offset(start, by: -1)
        summaryDate = payments.contains { $0.date >= last && $0.date < start } ? last : now
    }
}
