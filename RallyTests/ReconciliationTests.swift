import XCTest
import SwiftData
@testable import Wallet

final class ReconciliationTests: XCTestCase {
    @MainActor func testIntelligence() async throws {
        let store = try Ledger.makeStore(inMemory: true)
        let context = store.mainContext
        func all() throws -> [Payment] { try context.fetch(FetchDescriptor<Payment>()) }
        @discardableResult func capture(_ text: String, _ source: String = "SMS") throws -> String {
            try Ledger.capture(text, source: source, in: context)
        }
        let order = "INR 2400 spent on Card XX2345 at Amazon on 28-11-26 Order ID BUY123 Ref 900001"
        let partial = "Refund of INR 650 credited to Card XX2345 on 02-12-26 Original Ref 900001 Ref 910001"
        try capture(partial)
        let credit = try all()[0]
        XCTAssert(credit.kind == .refund && credit.originalReference == "900001" && credit.reference == "910001")
        XCTAssert(credit.needsAttention)
        try capture(order)
        let purchase = try all().first { $0.reference == "900001" }!
        XCTAssert(credit.originalID == purchase.id && !credit.needsAttention)
        try capture(partial, "Mail")
        let november = try Month(purchase.date, all())
        let december = try Month(credit.date, all())
        XCTAssert(november.spent == 175000 && december.spent == 0 && november.paid == 240000)
        try capture("INR 350 refunded on 03-12-26 Order ID BUY123 Ref 910002")
        try capture("INR 1450 refunded on 04-12-26 Original Ref 900001 Ref 910003")
        let after = try all()
        XCTAssert(Month(purchase.date, after).spent == 140000)
        XCTAssert(after.first { $0.reference == "910003" }!.needsAttention)
        Intelligence.unlink(credit, in: after)
        try capture(partial)
        XCTAssert(credit.originalID == nil)
        try Intelligence.link(credit, to: purchase, in: after)
        XCTAssert(Month(purchase.date, after).spent == 140000)
        let charge = "INR 300 spent at Blinkit on 09-12-26 Ref 800001"
        try capture(charge)
        let reversed = "Failed payment INR 300 reversed on 09-12-26 Original Ref 800001 Ref 810001"
        try capture(reversed)
        try capture(reversed, "Mail")
        try capture("INR 300 reversed on 09-12-26 Original Ref 800001 Ref 810002")
        let snapshot = try all()
        XCTAssert(snapshot.filter { $0.kind == .reversal && $0.originalID != nil }.count == 1)
        XCTAssert(Month(credit.date, snapshot).spent == 0)
        try capture("INR 300 spent at Blinkit on 09-12-26 Ref 800002")
        let held = try capture("INR 300 spent at Blinkit on 09-12-26", "Mail")
        let duplicates = try all()
        XCTAssert(held == "Saved for review" && Month(credit.date, duplicates).spent == 30000)
        let copy = duplicates.first { $0.possibleDuplicate }!
        let target = duplicates.first { $0.reference == "800002" }!
        try Intelligence.merge(copy, into: target, in: duplicates)
        XCTAssert(!copy.needsAttention && copy.mergedIntoID == target.id && copy.personal == 0)
        copy.mergedIntoID = nil
        XCTAssert(copy.needsAttention)
        copy.possibleDuplicate = false
        XCTAssert(Month(credit.date, duplicates).spent == 60000)

        let a = WalletAccount(name: "Salary", kind: .bank, lastFour: "1111")
        let b = WalletAccount(name: "Savings", kind: .bank, lastFour: "2222")
        try Ledger.save(context) { context.insert(a); context.insert(b) }
        let incoming = "INR 5000 credited to A/C XX2222 from Sam UPI Ref 700001"
        let outgoing = "INR 5000 debited from A/C XX1111 UPI Ref 700001"
        try capture(incoming)
        try capture(outgoing)
        try capture(incoming, "Mail")
        let legs = try all().filter { $0.reference == "700001" }
        XCTAssert(legs.count == 2 && legs.allSatisfy { $0.kind == .transfer && $0.personal == 0 })
        Intelligence.unlink(legs[0], in: legs)
        try capture(outgoing)
        XCTAssert(legs.allSatisfy { $0.peerID == nil } && legs.contains { $0.kind == .unclear })
        try capture("INR 5000 credited to A/C XX2222 from Sam UPI Ref 700002")
        let different = try all().first { $0.reference == "700002" }!
        XCTAssert(different.kind == .credit && different.peerID == nil)

        let flat = SplitGroup(name: "Flat", others: ["Asha"])
        let trip = SplitGroup(name: "Trip", others: ["Asha"])
        let shared = Payment("Dinner", 12000)
        shared.groupID = flat.id
        shared.shares = [5000, 5000]
        let other = Payment("Cab", 8000)
        other.groupID = trip.id
        other.shares = [4000, 4000]
        let back = Payment("Dinner refund", 6000, kind: .refund)
        try Ledger.save(context) {
            context.insert(flat); context.insert(trip)
            context.insert(shared); context.insert(other); context.insert(back)
            try Intelligence.link(back, to: shared, in: [shared, back])
        }
        let payment = "INR 20 credited to A/C XX1111 from Asha via UPI Ref 600001"
        try capture(payment)
        let rows = try all()
        let received = rows.first { $0.reference == "600001" }!
        XCTAssert(received.name == "Asha" && received.kind == .credit && received.needsAttention)
        XCTAssert(flat.balances(rows) == [2500,-2500] && ReturnBook(rows).cost(shared) == 3500)
        let options = Intelligence.repayments(received, groups: [trip,flat], items: rows)
        XCTAssert(options.count == 2 && options[0].nameMatch && options[0].group.id == flat.id)
        try Intelligence.confirm(options[0], for: received, in: rows)
        try capture(payment, "Mail")
        let settled = try all()
        XCTAssert(settled.count == rows.count && received.kind == .settlement && !received.needsAttention)
        XCTAssert(flat.balances(settled) == [500,-500] && trip.balances(settled) == [4000,-4000])
        Intelligence.unlink(received, in: settled)
        XCTAssert(received.kind == .credit && flat.balances(settled) == [2500,-2500])
        let odd = Payment("Largest", 999999999999)
        odd.shares = [333333333333, 666666666666]
        let adjustment = Payment("Partial", 123456789, kind: .refund)
        adjustment.originalID = odd.id
        XCTAssert(ReturnBook([odd, adjustment]).shares(odd).reduce(0, +) == odd.amount - adjustment.amount)
        try capture("INR 800 debited from A/C XX1111 Ref 500001")
        try capture("INR 800 debited from A/C XX1111 to Zepto Ref 500001", "Email")
        try capture("INR 125 credited to A/C XX1111 Ref 500002")
        try capture("INR 125 refunded to A/C XX1111 Original Ref 500001 Ref 500002", "Email")
        let enriched = try all().filter { $0.reference.hasPrefix("5000") }
        let full = enriched.first { $0.reference == "500001" }!
        XCTAssert(enriched.count == 2 && full.name == "Zepto" && full.category == "Groceries")
        XCTAssert(ReturnBook(enriched).cost(full) == 67500)
        XCTAssert(enriched.allSatisfy { $0.source == "SMS + Email" })
        for invalid in ["INR 600 refund initiated", "INR 50 reversal pending", "INR 20 not reversed"] {
            XCTAssert((try? BankAlert.parse(invalid)) == nil)
        }
        let one = Payment("Shop A", 10000)
        let two = Payment("Shop B", 10000)
        one.orderID = "SAME"
        two.orderID = "SAME"
        let ambiguous = Payment("Refund", 1000, kind: .refund)
        ambiguous.orderID = "SAME"
        Intelligence.reconcile(ambiguous, in: [one,two,ambiguous])
        XCTAssert(ambiguous.originalID == nil && ambiguous.needsAttention)
        let owed = Payment("Taxi", 10000)
        owed.groupID = trip.id
        owed.payer = 1
        owed.shares = [5000,5000]
        let sent = Payment("Asha", 5000)
        let outgoingMatch = Intelligence.repayments(sent, groups: [trip], items: [owed,sent])[0]
        try Intelligence.confirm(outgoingMatch, for: sent, in: [owed,sent])
        XCTAssert(sent.personal == 0 && trip.balances([owed,sent]) == [0,0])
        Intelligence.unlink(sent, in: [owed,sent])
        XCTAssert(sent.personal == 5000 && trip.balances([owed,sent]) == [-5000,5000])

    }
}
