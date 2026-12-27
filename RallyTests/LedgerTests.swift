import XCTest
import SwiftData
@testable import Wallet

final class LedgerTests: XCTestCase {
    @MainActor func testLedger() async throws {
        let store = try Ledger.makeStore(inMemory: true)
        let context = store.mainContext
        func entries() throws -> [Payment] { try context.fetch(FetchDescriptor<Payment>()) }
        let alert = "Rs.250.00 debited from A/C XX6789 to rajesh@upi on 19-12-26 UPI Ref 123456789012"
        _ = try Ledger.capture(alert, source: "SMS", in: context)
        let first = try entries()[0]
        XCTAssert(first.payeeID == "rajesh@upi" && first.personal == 25000 && first.category == Category.unknown)
        _ = try Ledger.capture(alert, source: "Mail", in: context)
        let merged = try entries()
        XCTAssert(merged.count == 1 && first.source.contains("Mail"))
        try Ledger.save(context) {
            first.category = "Health"
            try Ledger.remember(first, in: context)
        }
        _ = try Ledger.capture(alert.replacingOccurrences(of: "9012", with: "9013"), source: "SMS", in: context)
        let next = try entries()
        XCTAssert(next.count == 2 && next.allSatisfy { $0.category == "Health" && $0.personal == 25000 })
        _ = try Ledger.capture(alert.replacingOccurrences(of: "rajesh@", with: "another@"), source: "SMS", in: context)
        let other = try entries().first { $0.payeeID == "another@upi" }
        XCTAssert(other?.category == Category.unknown)
        let card = try BankAlert.parse("INR 1,200.00 spent on HDFC Bank Credit Card XX1234 at BLINKIT on 19-12-26").makePayment()
        XCTAssert(card.wallet == "Card ••1234" && card.category == "Groceries" && card.amount == 120000)
        for ignored in ["OTP 444444 for payment of INR 250", "Payment failed Rs.250 debited", "Your balance is INR 4500"] {
            XCTAssert((try? BankAlert.parse(ignored)) == nil)
        }
        let flat = SplitGroup(name: "Flat", others: ["Asha", "Ravi"])
        card.groupID = flat.id
        card.shares = Split.divide(card.amount, weights: [1,1,1])!
        let five = [card, Payment("Zepto", 45000), Payment("Zomato", 35000), Payment("Amazon", 150000), first]
        let testDate = Month.calendar.date(from: DateComponents(year: 2026, month: 12, day: 19))!
        XCTAssert(Month.calendar.isDate(card.date, inSameDayAs: testDate))
        for item in five { item.date = testDate }
        let month = Month(testDate, five)
        XCTAssert(month.spent == 295000 && month.paid == 375000)
        XCTAssert(month.categories.values.reduce(0,+) == month.spent)
        XCTAssert(Split.divide(10000, weights: [1,1,1]) == [3334,3333,3333])
        XCTAssert(Split.divide(9000, weights: [0,2,1]) == [0,6000,3000])
        let electricity = Payment("Electricity", 90000)
        electricity.groupID = flat.id
        electricity.payer = 1
        electricity.shares = [30000,30000,30000]
        let dinner = Payment("Dinner", 60000)
        dinner.groupID = flat.id
        dinner.payer = 2
        dinner.shares = [0,30000,30000]
        let bills = [card,electricity,dinner]
        let balances = flat.balances(bills)
        XCTAssert(balances == [50000,-10000,-40000])
        let payments = Split.settle(balances)
        XCTAssert(payments.count == 2 && payments[0].amount == 40000 && payments[0].from == 2)
        let partial = Payment("Ravi", 10000, kind: .settlement)
        partial.groupID = flat.id
        partial.payer = 2
        partial.receiver = 0
        XCTAssert(flat.balances(bills + [partial]) == [40000,-10000,-30000])
        XCTAssert(SplitGroup(name: "Trip", others: ["Asha"]).balances(bills) == [0,0])
        let refund = Payment("Shop", 5000, kind: .refund)
        refund.originalID = first.id
        XCTAssert(Month(testDate, five + [refund, partial, Payment("Bill", 10000, kind: .cardBill)]).spent == 290000)
        try checkAccounts(context, first: first, date: testDate)
        try checkCategories(context, date: testDate)

    }

    @MainActor private func checkCategories(_ context: ModelContext, date: Date) throws {
        func catalog() throws -> CategoryCatalog {
            CategoryCatalog(try context.fetch(FetchDescriptor<SpendingCategory>()))
        }
        let food = try catalog()["Dining"]!
        let legacy = Payment("Restaurant", 50000, date: date, category: "Dining")
        let cafe = Payment("Coffee House", 12000, date: date)
        let other = Payment("COFFEE  HOUSE", 22000, date: date)
        let sameName = Payment("Coffee House", 15000, date: date, payeeID: "other@upi")
        let transfer = Payment("Coffee House", 5000, date: date, kind: .transfer)
        let bills = [legacy, cafe, other, sameName, transfer]
        try Ledger.save(context) { for item in bills { context.insert(item) } }
        var root = CategoryDraft(food)
        root.name = "Food"
        try root.save(food, in: context)
        var child = CategoryDraft(parent: food)
        child.name = "Cafés"
        child.icon = "cup.and.saucer"
        child.color = "Orange"
        let cafes = try child.save(in: context)
        let values = try catalog()
        XCTAssert(values.path(cafes.key) == "Food › Cafés" && values.title(legacy.category) == "Food")
        XCTAssert(child.validation(nil, in: values) != nil)
        var circular = CategoryDraft(food)
        circular.parent = cafes.key
        XCTAssert(circular.validation(food, in: values) != nil)
        var draft = RuleDraft(payment: cafe)
        draft.category = cafes.key
        XCTAssert(bills.filter { $0.matchesRule(draft.key) }.count == 2)
        try draft.save(applying: [cafe.id], in: context)
        XCTAssert(cafe.category == cafes.key && other.category == Category.unknown)
        let rule = try context.fetch(FetchDescriptor<PayeeRule>()).first { $0.address == draft.key }!
        let raw = "INR 120 spent on Card XX4321 at Coffee House on 19-12-26 Ref 1020304050"
        _ = try Ledger.capture(raw, source: "SMS", in: context)
        let imported = try context.fetch(FetchDescriptor<Payment>()).first { $0.reference == "1020304050" }!
        XCTAssert(imported.category == cafes.key)
        try Ledger.classify(sameName, in: context)
        XCTAssert(sameName.category == Category.unknown)
        let report = Month(date, bills + [imported])
        let totals = values.totals(report)
        XCTAssert(totals[food.key] == 74000 && totals.values.reduce(0,+) == report.spent)
        try Ledger.save(context) { food.archived = true }
        let next = Payment("coffee house", 25000)
        try Ledger.classify(next, in: context)
        XCTAssert(next.category == Category.unknown && imported.category == cafes.key)
        try Ledger.save(context) { food.archived = false }
        try Ledger.classify(next, in: context)
        XCTAssert(next.category == cafes.key)
        draft.category = "Shopping"
        try draft.save(rule, in: context)
        try Ledger.classify(next, in: context)
        XCTAssert(next.category == "Shopping" && cafe.category == cafes.key)
        try Ledger.save(context) { context.delete(rule) }
        try Ledger.classify(next, in: context)
        XCTAssert(next.category == Category.unknown)
        var upi = RuleDraft(payment: sameName)
        upi.category = cafes.key
        try upi.save(in: context)
        let changedName = Payment("Different name", 5000, payeeID: "OTHER@upi")
        try Ledger.classify(changedName, in: context)
        XCTAssert(changedName.category == cafes.key)
        var custom = CategoryDraft()
        custom.name = "Learning"
        let learning = try custom.save(in: context)
        var moved = CategoryDraft(cafes)
        moved.parent = learning.key
        try moved.save(cafes, in: context)
        let movedCatalog = try catalog()
        XCTAssert(movedCatalog.totals(report)[learning.key] == 24000 && movedCatalog.totals(report)[food.key] == 50000)
    }

    @MainActor private func checkAccounts(_ context: ModelContext, first: Payment, date: Date) throws {
        var draft = AccountDraft()
        draft.name = "Savings"
        draft.kind = .bank
        draft.lastFour = "6789"
        draft.addresses = "Mine@upi, second@bank"
        let bank = try draft.save(nil, in: context)
        XCTAssert(first.account == nil && WalletAccount.match(first, in: [bank])?.id == bank.id)
        try Ledger.save(context) { first.account = bank }
        let rules = try context.fetch(FetchDescriptor<PayeeRule>())
        XCTAssert(rules.filter { $0.ownerAccountID == bank.id }.count == 2)
        var card = AccountDraft()
        card.name = "Travel"
        card.issuer = "HDFC"
        card.lastFour = "6789"
        card.addresses = "mine@upi"
        XCTAssert(card.validation(existing: nil, accounts: [bank], rules: rules) != nil)
        card.addresses = ""
        let travel = try card.save(nil, in: context)
        let alert = "INR 600.00 spent on HDFC Credit Card XX6789 at ZOMATO on 19-12-26 Ref 999990123456"
        let recorded = try Ledger.capture(alert, source: "SMS", in: context)
        XCTAssert(recorded == "Recorded")
        let duplicate = try Ledger.capture(alert, source: "Email", in: context)
        XCTAssert(duplicate == "Already recorded")
        let own = "Rs.400 debited from A/C XX6789 to MINE@upi on 19-12-26 UPI Ref 999990123457"
        _ = try Ledger.capture(own, source: "SMS", in: context)
        let entries = try context.fetch(FetchDescriptor<Payment>())
        XCTAssert(entries.filter { $0.reference == "999990123456" }.count == 1)
        let transfer = entries.first { $0.reference == "999990123457" }!
        XCTAssert(transfer.kind == .transfer, "Expected transfer for \(transfer.payeeID), received \(transfer.type)")
        XCTAssert(transfer.account?.id == bank.id, "Source \(transfer.wallet) linked to \(transfer.walletLabel)")
        XCTAssert(transfer.personal == 0)
        let charge = entries.first { $0.reference == "999990123456" }!
        XCTAssert(charge.account?.id == travel.id)
        let other = WalletAccount(name: "Shopping", kind: .credit, issuer: "HSBC", lastFour: "6789")
        XCTAssert(WalletAccount.match(charge, in: [other,travel]) == nil)
        XCTAssert(WalletAccount.match(charge, in: [other,travel], alert: alert)?.id == travel.id)
        card.name = "Rewards"
        _ = try card.save(travel, in: context)
        XCTAssert(charge.walletLabel == "Rewards ••6789")
        try Ledger.save(context) { travel.archived = true }
        XCTAssert(WalletAccount.match(charge, in: [travel]) == nil)
        XCTAssert(WalletAccount.match(charge, in: [travel,other]) == nil)
        XCTAssert(WalletAccount.match(charge, in: [travel,other], alert: alert) == nil)
        let refund = Payment("Zomato", 10000, date: date, kind: .refund)
        refund.account = travel
        let month = WalletMonth(travel, date: date, payments: entries + [refund])
        XCTAssert(month.purchases == 60000 && month.refunds == 10000)
        draft.addresses = ""
        _ = try draft.save(bank, in: context)
        let after = try context.fetch(FetchDescriptor<PayeeRule>())
        XCTAssert(!after.contains { $0.ownerAccountID == bank.id } && transfer.kind == .transfer)
    }
}
