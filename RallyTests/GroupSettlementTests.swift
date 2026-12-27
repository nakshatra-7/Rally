import XCTest
import SwiftData
@testable import Wallet

final class GroupSettlementTests: XCTestCase {
    @MainActor func testGroups() async throws {
        let store = try Ledger.makeStore(inMemory: true)
        let context = store.mainContext
        func all() throws -> [Payment] { try context.fetch(FetchDescriptor<Payment>()) }
        let flat = SplitGroup(name: "Flat", others: ["Asha", "Ravi"])
        context.insert(flat)
        let time = Month.calendar.date(from: DateComponents(year: 2025, month: 2, day: 5))!
        let later = SpendingReport.offset(time, by: 1)
        for (i, amount) in [120000, 90000, 60000].enumerated() {
            var draft = BillDraft(group: flat)
            draft.name = ["Groceries","Electricity","Dinner"][i]
            draft.payer = i
            draft.date = time
            draft.amount = Paise(amount).entry
            try draft.save(in: context)
        }
        let first = try GroupLedger(flat, payments: all())
        XCTAssert(first.total == 270000 && first.members.map(\.closing) == [30000,0,-30000])
        XCTAssert(first.simplified == [Transfer(from: 2, to: 0, amount: 30000)])
        XCTAssert(first.direct == [Transfer(from: 1, to: 0, amount: 10000),
                                      Transfer(from: 2, to: 0, amount: 20000),
                                      Transfer(from: 2, to: 1, amount: 10000)])
        let dinner = first.entries.first { $0.name == "Dinner" }!
        var edit = BillDraft(group: flat, payment: dinner)
        edit.recipe.inputs[0] = "0"
        try edit.save(in: context)
        let changed = try GroupLedger(flat, payments: all())
        XCTAssert(changed.members.map(\.closing) == [50000,-10000,-40000] && changed.entries.count == 3)
        edit.recipe.inputs[0] = "1"
        try edit.save(in: context)
        flat.directPayments = true
        let incoming = Payment("Asha", 10000, kind: .credit)
        let options = try Intelligence.repayments(incoming, groups: [flat], items: all())
        XCTAssert(options.contains { $0.from == 1 && $0.limit == 10000 })
        let tooMuch = Transfer(from: 2, to: 0, amount: 20001)
        do {
            try flat.record(tooMuch, on: later, note: "", in: context)
            XCTFail("Overpayment was accepted")
        } catch is GroupError {}
        flat.directPayments = false
        try flat.record(Transfer(from: 2, to: 0, amount: 25000), on: later, note: "private record", in: context)
        let partial = try GroupLedger(flat, payments: all())
        XCTAssert(partial.members.map(\.closing) == [5000,0,-5000])
        XCTAssert(partial.direct == [Transfer(from: 1, to: 0, amount: 5000), Transfer(from: 2, to: 1, amount: 5000)])
        let old = try GroupLedger(flat, payments: all(), month: time)
        let statement = try GroupLedger(flat, payments: all(), month: later)
        XCTAssert(old.simplified == first.simplified && statement.members[0].opening == 30000)
        XCTAssert(statement.members[0].received == 25000 && statement.members[0].closing == 5000)
        XCTAssert(!statement.summary(catalog: CategoryCatalog([]), detailed: true).contains("private record"))
        let month = try Month(later, all())
        XCTAssert(month.spent == 0 && month.paid == 0)
        try flat.record(partial.plan[0], on: later, note: "", in: context)
        let settled = try GroupLedger(flat, payments: all())
        XCTAssert(settled.direct.isEmpty && settled.simplified.isEmpty)
        let last = settled.entries.first { $0.kind == .settlement && $0.amount == 5000 }!
        try Ledger.save(context) { context.delete(last) }
        let undone = try GroupLedger(flat, payments: all())
        XCTAssert(undone.plan == partial.plan)
        flat.members.append("Sam")
        flat.inactive = [1]
        let expanded = try GroupLedger(flat, payments: all())
        XCTAssert(expanded.members.map(\.closing) == [5000,0,-5000,0])
        let existing = BillDraft(group: flat, payment: dinner)
        XCTAssert(existing.shares == [20000,20000,20000,0])
        var draft = BillDraft(group: flat)
        draft.amount = "120"
        XCTAssert(draft.shares == [4000,0,4000,4000])

        var recipe = BillRecipe(mode: .percent, inputs: ["33.33","33.33","33.34"])
        XCTAssert(recipe.split(10001) == [3333,3333,3335])
        recipe.inputs = ["100","",""]
        XCTAssert(recipe.split(101) == [101,0,0])
        recipe.inputs = ["10","10","10"]
        XCTAssert(recipe.split(1000) == nil)
        recipe.mode = .exact
        recipe.inputs = ["50.10","", "49.90"]
        XCTAssert(recipe.split(10000) == [5010,0,4990] && recipe.split(10001) == nil)
        recipe.mode = .weights
        recipe.inputs = ["1","2",""]
        XCTAssert(recipe.split(10001) == [3334,6667,0])
        recipe.inputs = ["-1","0","1"]
        XCTAssert(recipe.split(1000) == nil)

        let trip = SplitGroup(name: "Trip", others: ["Asha","Ravi"])
        context.insert(trip)
        let card = WalletAccount(name: "Rewards", kind: .credit, lastFour: "1289")
        context.insert(card)
        var bill = BillDraft(group: trip)
        bill.name = "Hotel"
        bill.amount = "1000"
        bill.date = time
        bill.payer = -1
        bill.contributions = ["400","600",""]
        bill.account = card
        bill.choose(.items)
        bill.recipe.lines = [BillLine(name: "Room", amount: "900", participants: [0,1,2]),
                             BillLine(name: "Breakfast", amount: "100", participants: [1,2])]
        XCTAssert(bill.shares == [30000,35000,35000])
        try bill.save(in: context)
        let hotel = try all().first { $0.name == "Hotel" }!
        let reopened = BillDraft(group: trip, payment: hotel)
        XCTAssert(reopened.recipe.lines.count == 2 && reopened.shares == bill.shares && reopened.paid == bill.paid)
        XCTAssert(hotel.funded == 40000 && hotel.personal == 30000 && hotel.account?.id == card.id)
        let refund = Payment("Return", 10000, date: later, kind: .refund)
        try Intelligence.link(refund, to: hotel, in: [hotel,refund])
        let excess = Payment("Excess", 31000, date: later, kind: .refund)
        XCTAssert(Intelligence.purchases(for: excess, in: [hotel,refund,excess]).isEmpty)
        let group = GroupLedger(trip, payments: [hotel,refund])
        XCTAssert(group.members.map(\.closing) == [3000,28500,-31500])
        let report = SpendingReport(time, payments: [hotel,refund], groups: [trip], catalog: CategoryCatalog([]))
        XCTAssert(report.month.paid == 40000 && report.month.spent == 27000)
        XCTAssert(report.group(trip.id).closing == 3000 && report.covered == 10000 && report.returned == 3000)
        let purchase = Payment("rajesh@upi", 150000, date: time, category: "Health", wallet: "Bank 1234")
        context.insert(purchase)
        var split = BillDraft(group: trip, payment: purchase)
        split.amount = "600"
        try split.save(in: context)
        let linked = GroupLedger(trip, payments: [purchase])
        XCTAssert(purchase.amount == 150000 && purchase.personal == 110000 && linked.total == 60000)
        let summary = linked.summary(catalog: CategoryCatalog([]), detailed: true)
        XCTAssert(!summary.contains("rajesh") && !summary.contains("1234") && !summary.contains(purchase.amount.money))
        for n in 2...7 {
            let group = SplitGroup(name: "Test", others: (1..<n).map { String($0) })
            var items: [Payment] = []
            for j in 0..<25 {
                let payment = Payment("Bill", Paise(5000 + 43 * j))
                payment.groupID = group.id
                payment.payer = (j * 7 + 1) % n
                payment.shares = Split.divide(payment.amount, weights: (0..<n).map { Int64(($0 + j) % 4 + 1) })!
                items.append(payment)
            }
            let ledger = GroupLedger(group, payments: items)
            for plan in [ledger.direct, ledger.simplified] {
                var net = group.balances(items)
                for step in plan { net[step.from] += step.amount; net[step.to] -= step.amount }
                XCTAssert(net.allSatisfy { $0 == 0 })
            }
        }

    }
}
