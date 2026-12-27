import XCTest
import SwiftData
@testable import Wallet

final class SpendingTests: XCTestCase {
    @MainActor func testSpending() async {
        func date(_ month: Int, _ day: Int, _ year: Int = 2026) -> Date {
            Month.calendar.date(from: DateComponents(year: year, month: month, day: day))!
        }
        let today = date(12, 15)
        let flat = SplitGroup(name: "Flat", others: ["Asha"])
        let one = WalletAccount(name: "Daily", kind: .credit, lastFour: "1111")
        let two = WalletAccount(name: "Daily", kind: .credit, lastFour: "1111")
        let food = SpendingCategory("Dining", key: "Dining")
        let delivery = SpendingCategory("Delivery", parent: food.key)
        let catalog = CategoryCatalog([food, delivery])
        let old = Payment("Rent", 60000, date: date(11, 20), category: "Rent")
        old.groupID = flat.id
        old.shares = [30000, 30000]
        let grocery = Payment("Blinkit", 120000, date: date(12, 5), category: "Groceries", method: "Card")
        grocery.groupID = flat.id
        grocery.shares = [40000, 60000]
        grocery.account = one
        let refund = Payment("Return", 30000, date: date(1, 3, 2027), kind: .refund)
        refund.originalID = grocery.id
        let covered = Payment("Power", 30000, date: date(12, 6), category: "Utilities")
        covered.groupID = flat.id
        covered.payer = 1
        covered.shares = [15000,15000]
        let repayment = Payment("Asha", 20000, date: date(12, 12), kind: .settlement)
        repayment.groupID = flat.id
        repayment.payer = 1
        repayment.receiver = 0
        let duplicate = Payment("Blinkit", 120000, date: date(12, 5))
        duplicate.possibleDuplicate = true
        let prior = Payment("Zomato", 40000, date: date(11, 15), category: "Dining")
        let lunch = Payment("ZOMATO", 50000, date: date(12, 8), category: delivery.key)
        lunch.account = two
        let dinner = Payment("zomato", 40000, date: date(12, 10), category: delivery.key)
        dinner.account = one
        let rows = [old, grocery, refund, covered, repayment, duplicate, prior, lunch, dinner,
                    Payment("Transfer", 50000, date: today, kind: .transfer),
                    Payment("Bill", 30000, date: today, kind: .cardBill)]
        func report(_ date: Date, now: Date) -> SpendingReport {
            SpendingReport(date, payments: rows, groups: [flat], catalog: catalog, today: now)
        }
        let open = report(today, now: today)
        XCTAssert(open.previous.spent == 40000 && open.month.spent == 165000)
        XCTAssert(open.review.count == 1 && open.review[0].id == duplicate.id)
        let closed = report(today, now: date(1, 4, 2027))
        XCTAssert(!closed.current && closed.previous.spent == 70000)
        XCTAssert(closed.month.spent == 150000 && closed.month.paid == 210000)
        XCTAssert(closed.month.paid - closed.covered + closed.borrowed - closed.returned == closed.month.spent)
        XCTAssert(closed.returned == 15000)
        for axis in SpendingAxis.allCases {
            let total = closed.rows(axis).reduce(Paise(0)) { $0 + $1.now.total }
            let expected: Paise = axis == .group ? 45000 : [.wallet,.method].contains(axis) ? 210000 : 150000
            XCTAssert(total == expected)
        }
        let wallets = closed.rows(.wallet).filter { $0.now.total > 0 }
        XCTAssert(wallets.count == 2 && wallets[0].now.total == 160000)
        let dining = closed.rows(.category).first { $0.id == "Dining" }!
        XCTAssert(dining.now.count == 2 && dining.now.average == 45000 && dining.delta == 50000)
        XCTAssert(dining.effects?.frequency == 40000 && dining.effects?.average == 10000)
        XCTAssert(closed.rows(.merchant).first { $0.id == "merchant:zomato" }?.now.count == 2)
        XCTAssert(closed.trend(for: dining).suffix(2).map(\.amount) == [40000,90000])
        XCTAssert(closed.trend().count == 6 && closed.trend().last?.amount == closed.month.spent)
        let balances = closed.group(flat.id)
        XCTAssert(balances.opening == 30000 && balances.share == 45000 && balances.funded == 75000)
        XCTAssert(balances.received == 20000 && balances.closing == 40000)
        XCTAssert(balances.closing == flat.balances(rows)[0])
        let empty = report(date(10,1), now: today)
        XCTAssert(empty.month.spent == 0 && empty.highlight == nil && empty.rows(.category).isEmpty)
        let jan = report(date(1,4,2027), now: date(1,4,2027))
        XCTAssert(jan.month.spent == 0 && jan.previous.purchases.isEmpty && jan.activity.count == 1)
        let settlementOnly = SpendingReport(today, payments: [old,repayment], groups: [flat], catalog: catalog, today: today)
        XCTAssert(settlementOnly.activeRows(settlementOnly.rows(.group)).count == 1)
        XCTAssert(settlementOnly.group(flat.id).closing == 10000 && settlementOnly.month.spent == 0)
        let march = report(date(3,31), now: date(3,31))
        XCTAssert(march.comparisonPeriod == "February")

    }
}
