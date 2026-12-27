import XCTest
@testable import Wallet

final class ViewModelTests: XCTestCase {
    @MainActor func testReviewAndSearchUseTheSamePaymentsAsHome() async {
        let now = Date.now
        let flat = SplitGroup(name: "Flat", others: ["Sam"])
        let bill = Payment("Unknown shop", 10000, date: now, payeeID: "shop@upi")
        bill.groupID = flat.id
        bill.shares = [5000,5000]
        let other = Payment("Blinkit", 3000, date: now, category: "Groceries")
        let home = HomeViewModel(payments: [bill, other], groups: [flat], events: [], now: now)
        XCTAssertEqual(home.owed, 5000)
        XCTAssertEqual(home.owing, 0)
        XCTAssertEqual(home.month.spent, 8000)
        XCTAssertEqual(home.pending.map(\.id), [bill.id])
        let activity = ActivityViewModel(payments: home.payments, catalog: CategoryCatalog([]),
                                         returns: ReturnBook(home.payments), review: true,
                                         search: "SHOP@upi", filters: ActivityFilters())
        XCTAssertEqual(activity.matches.map(\.id), home.pending.map(\.id))
        XCTAssertEqual(activity.days.count, 1)
    }
}
