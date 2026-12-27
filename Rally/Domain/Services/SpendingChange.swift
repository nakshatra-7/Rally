import Foundation

enum SpendingChange {
    // Hold the earlier average constant, then attribute the rest to a change in ticket size.
    // Round one component only, so the two effects always add back to the exact change.
    static func effects(before: PurchaseStats, now: PurchaseStats) -> (frequency: Paise, average: Paise)? {
        guard before.count > 0, now.count > 0 else { return nil }
        let count = Paise(before.count)
        let product = before.total.multipliedFullWidth(by: Paise(now.count))
        let (quotient, remainder) = count.dividingFullWidth(product)
        let expected = quotient + (2 * remainder >= count ? 1 : 0)
        return (expected - before.total, now.total - expected)
    }
}
