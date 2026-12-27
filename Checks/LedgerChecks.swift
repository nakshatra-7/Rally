import Foundation
import SwiftData

// Compile with Ledger.swift, Accounts.swift, Categories.swift, Intelligence.swift, GroupLedger.swift, Analysis.swift and Capture.swift.
@main
struct LedgerChecks {
    @MainActor static func main() throws {
        let store = try Ledger.makeStore(inMemory: true)
        let context = store.mainContext
        func entries() throws -> [Payment] { try context.fetch(FetchDescriptor<Payment>()) }
        let alert = "Rs.250.00 debited from A/C XX6789 to rajesh@upi on 19-12-26 UPI Ref 123456789012"
        _ = try Ledger.capture(alert, source: "SMS", in: context)
        let first = try entries()[0]
        precondition(first.payeeID == "rajesh@upi" && first.personal == 25000 && first.category == Category.unknown)
        _ = try Ledger.capture(alert, source: "Mail", in: context)
        let merged = try entries()
        precondition(merged.count == 1 && first.source.contains("Mail"))
        try Ledger.save(context) {
            first.category = "Health"
            try Ledger.remember(first, in: context)
        }
        _ = try Ledger.capture(alert.replacingOccurrences(of: "9012", with: "9013"), source: "SMS", in: context)
        let next = try entries()
        precondition(next.count == 2 && next.allSatisfy { $0.category == "Health" && $0.personal == 25000 })
        _ = try Ledger.capture(alert.replacingOccurrences(of: "rajesh@", with: "another@"), source: "SMS", in: context)
        let other = try entries().first { $0.payeeID == "another@upi" }
        precondition(other?.category == Category.unknown)
        let card = try BankAlert.parse("INR 1,200.00 spent on HDFC Bank Credit Card XX1234 at BLINKIT on 19-12-26").makePayment()
        precondition(card.wallet == "Card ••1234" && card.category == "Groceries" && card.amount == 120000)
        for ignored in ["OTP 444444 for payment of INR 250", "Payment failed Rs.250 debited", "Your balance is INR 4500"] {
            precondition((try? BankAlert.parse(ignored)) == nil)
        }
        let flat = SplitGroup(name: "Flat", others: ["Asha", "Ravi"])
        card.groupID = flat.id
        card.shares = Split.divide(card.amount, weights: [1,1,1])!
        let five = [card, Payment("Zepto", 45000), Payment("Zomato", 35000), Payment("Amazon", 150000), first]
        let testDate = Month.calendar.date(from: DateComponents(year: 2026, month: 12, day: 19))!
        precondition(Month.calendar.isDate(card.date, inSameDayAs: testDate))
        for item in five { item.date = testDate }
        let month = Month(testDate, five)
        precondition(month.spent == 295000 && month.paid == 375000)
        precondition(month.categories.values.reduce(0,+) == month.spent)
        precondition(Split.divide(10000, weights: [1,1,1]) == [3334,3333,3333])
        precondition(Split.divide(9000, weights: [0,2,1]) == [0,6000,3000])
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
        precondition(balances == [50000,-10000,-40000])
        let payments = Split.settle(balances)
        precondition(payments.count == 2 && payments[0].amount == 40000 && payments[0].from == 2)
        let partial = Payment("Ravi", 10000, kind: .settlement)
        partial.groupID = flat.id
        partial.payer = 2
        partial.receiver = 0
        precondition(flat.balances(bills + [partial]) == [40000,-10000,-30000])
        precondition(SplitGroup(name: "Trip", others: ["Asha"]).balances(bills) == [0,0])
        let refund = Payment("Shop", 5000, kind: .refund)
        refund.originalID = first.id
        precondition(Month(testDate, five + [refund, partial, Payment("Bill", 10000, kind: .cardBill)]).spent == 290000)
        try checkAccounts(context, first: first, date: testDate)
        try checkCategories(context, date: testDate)
        try checkIntelligence()
        checkSpending()
        try checkGroups()
        try checkWorkflow()
        print("Passed categories, merchant rules, wallets, capture, deduplication, accounting, splits and repayments.")
    }

    @MainActor static func checkCategories(_ context: ModelContext, date: Date) throws {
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
        precondition(values.path(cafes.key) == "Food › Cafés" && values.title(legacy.category) == "Food")
        precondition(child.validation(nil, in: values) != nil)
        var circular = CategoryDraft(food)
        circular.parent = cafes.key
        precondition(circular.validation(food, in: values) != nil)
        var draft = RuleDraft(payment: cafe)
        draft.category = cafes.key
        precondition(bills.filter { $0.matchesRule(draft.key) }.count == 2)
        try draft.save(applying: [cafe.id], in: context)
        precondition(cafe.category == cafes.key && other.category == Category.unknown)
        let rule = try context.fetch(FetchDescriptor<PayeeRule>()).first { $0.address == draft.key }!
        let raw = "INR 120 spent on Card XX4321 at Coffee House on 19-12-26 Ref 1020304050"
        _ = try Ledger.capture(raw, source: "SMS", in: context)
        let imported = try context.fetch(FetchDescriptor<Payment>()).first { $0.reference == "1020304050" }!
        precondition(imported.category == cafes.key)
        try Ledger.classify(sameName, in: context)
        precondition(sameName.category == Category.unknown)
        let report = Month(date, bills + [imported])
        let totals = values.totals(report)
        precondition(totals[food.key] == 74000 && totals.values.reduce(0,+) == report.spent)
        try Ledger.save(context) { food.archived = true }
        let next = Payment("coffee house", 25000)
        try Ledger.classify(next, in: context)
        precondition(next.category == Category.unknown && imported.category == cafes.key)
        try Ledger.save(context) { food.archived = false }
        try Ledger.classify(next, in: context)
        precondition(next.category == cafes.key)
        draft.category = "Shopping"
        try draft.save(rule, in: context)
        try Ledger.classify(next, in: context)
        precondition(next.category == "Shopping" && cafe.category == cafes.key)
        try Ledger.save(context) { context.delete(rule) }
        try Ledger.classify(next, in: context)
        precondition(next.category == Category.unknown)
        var upi = RuleDraft(payment: sameName)
        upi.category = cafes.key
        try upi.save(in: context)
        let changedName = Payment("Different name", 5000, payeeID: "OTHER@upi")
        try Ledger.classify(changedName, in: context)
        precondition(changedName.category == cafes.key)
        var custom = CategoryDraft()
        custom.name = "Learning"
        let learning = try custom.save(in: context)
        var moved = CategoryDraft(cafes)
        moved.parent = learning.key
        try moved.save(cafes, in: context)
        let movedCatalog = try catalog()
        precondition(movedCatalog.totals(report)[learning.key] == 24000 && movedCatalog.totals(report)[food.key] == 50000)
    }

    @MainActor static func checkAccounts(_ context: ModelContext, first: Payment, date: Date) throws {
        var draft = AccountDraft()
        draft.name = "Savings"
        draft.kind = .bank
        draft.lastFour = "6789"
        draft.addresses = "Mine@upi, second@bank"
        let bank = try draft.save(nil, in: context)
        precondition(first.account == nil && WalletAccount.match(first, in: [bank])?.id == bank.id)
        try Ledger.save(context) { first.account = bank }
        let rules = try context.fetch(FetchDescriptor<PayeeRule>())
        precondition(rules.filter { $0.ownerAccountID == bank.id }.count == 2)
        var card = AccountDraft()
        card.name = "Travel"
        card.issuer = "HDFC"
        card.lastFour = "6789"
        card.addresses = "mine@upi"
        precondition(card.validation(existing: nil, accounts: [bank], rules: rules) != nil)
        card.addresses = ""
        let travel = try card.save(nil, in: context)
        let alert = "INR 600.00 spent on HDFC Credit Card XX6789 at ZOMATO on 19-12-26 Ref 999990123456"
        let recorded = try Ledger.capture(alert, source: "SMS", in: context)
        precondition(recorded == "Recorded")
        let duplicate = try Ledger.capture(alert, source: "Email", in: context)
        precondition(duplicate == "Already recorded")
        let own = "Rs.400 debited from A/C XX6789 to MINE@upi on 19-12-26 UPI Ref 999990123457"
        _ = try Ledger.capture(own, source: "SMS", in: context)
        let entries = try context.fetch(FetchDescriptor<Payment>())
        precondition(entries.filter { $0.reference == "999990123456" }.count == 1)
        let transfer = entries.first { $0.reference == "999990123457" }!
        precondition(transfer.kind == .transfer, "Expected transfer for \(transfer.payeeID), received \(transfer.type)")
        precondition(transfer.account?.id == bank.id, "Source \(transfer.wallet) linked to \(transfer.walletLabel)")
        precondition(transfer.personal == 0)
        let charge = entries.first { $0.reference == "999990123456" }!
        precondition(charge.account?.id == travel.id)
        let other = WalletAccount(name: "Shopping", kind: .credit, issuer: "HSBC", lastFour: "6789")
        precondition(WalletAccount.match(charge, in: [other,travel]) == nil)
        precondition(WalletAccount.match(charge, in: [other,travel], alert: alert)?.id == travel.id)
        card.name = "Rewards"
        _ = try card.save(travel, in: context)
        precondition(charge.walletLabel == "Rewards ••6789")
        try Ledger.save(context) { travel.archived = true }
        precondition(WalletAccount.match(charge, in: [travel]) == nil)
        precondition(WalletAccount.match(charge, in: [travel,other]) == nil)
        precondition(WalletAccount.match(charge, in: [travel,other], alert: alert) == nil)
        let refund = Payment("Zomato", 10000, date: date, kind: .refund)
        refund.account = travel
        let month = WalletMonth(travel, date: date, payments: entries + [refund])
        precondition(month.purchases == 60000 && month.refunds == 10000)
        draft.addresses = ""
        _ = try draft.save(bank, in: context)
        let after = try context.fetch(FetchDescriptor<PayeeRule>())
        precondition(!after.contains { $0.ownerAccountID == bank.id } && transfer.kind == .transfer)
    }
}

extension LedgerChecks {
    @MainActor static func checkIntelligence() throws {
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
        precondition(credit.kind == .refund && credit.originalReference == "900001" && credit.reference == "910001")
        precondition(credit.needsAttention)
        try capture(order)
        let purchase = try all().first { $0.reference == "900001" }!
        precondition(credit.originalID == purchase.id && !credit.needsAttention)
        try capture(partial, "Mail")
        let november = try Month(purchase.date, all())
        let december = try Month(credit.date, all())
        precondition(november.spent == 175000 && december.spent == 0 && november.paid == 240000)
        try capture("INR 350 refunded on 03-12-26 Order ID BUY123 Ref 910002")
        try capture("INR 1450 refunded on 04-12-26 Original Ref 900001 Ref 910003")
        let after = try all()
        precondition(Month(purchase.date, after).spent == 140000)
        precondition(after.first { $0.reference == "910003" }!.needsAttention)
        Intelligence.unlink(credit, in: after)
        try capture(partial)
        precondition(credit.originalID == nil)
        try Intelligence.link(credit, to: purchase, in: after)
        precondition(Month(purchase.date, after).spent == 140000)
        let charge = "INR 300 spent at Blinkit on 09-12-26 Ref 800001"
        try capture(charge)
        let reversed = "Failed payment INR 300 reversed on 09-12-26 Original Ref 800001 Ref 810001"
        try capture(reversed)
        try capture(reversed, "Mail")
        try capture("INR 300 reversed on 09-12-26 Original Ref 800001 Ref 810002")
        let snapshot = try all()
        precondition(snapshot.filter { $0.kind == .reversal && $0.originalID != nil }.count == 1)
        precondition(Month(credit.date, snapshot).spent == 0)
        try capture("INR 300 spent at Blinkit on 09-12-26 Ref 800002")
        let held = try capture("INR 300 spent at Blinkit on 09-12-26", "Mail")
        let duplicates = try all()
        precondition(held == "Saved for review" && Month(credit.date, duplicates).spent == 30000)
        let copy = duplicates.first { $0.possibleDuplicate }!
        let target = duplicates.first { $0.reference == "800002" }!
        try Intelligence.merge(copy, into: target, in: duplicates)
        precondition(!copy.needsAttention && copy.mergedIntoID == target.id && copy.personal == 0)
        copy.mergedIntoID = nil
        precondition(copy.needsAttention)
        copy.possibleDuplicate = false
        precondition(Month(credit.date, duplicates).spent == 60000)

        let a = WalletAccount(name: "Salary", kind: .bank, lastFour: "1111")
        let b = WalletAccount(name: "Savings", kind: .bank, lastFour: "2222")
        try Ledger.save(context) { context.insert(a); context.insert(b) }
        let incoming = "INR 5000 credited to A/C XX2222 from Sam UPI Ref 700001"
        let outgoing = "INR 5000 debited from A/C XX1111 UPI Ref 700001"
        try capture(incoming)
        try capture(outgoing)
        try capture(incoming, "Mail")
        let legs = try all().filter { $0.reference == "700001" }
        precondition(legs.count == 2 && legs.allSatisfy { $0.kind == .transfer && $0.personal == 0 })
        Intelligence.unlink(legs[0], in: legs)
        try capture(outgoing)
        precondition(legs.allSatisfy { $0.peerID == nil } && legs.contains { $0.kind == .unclear })
        try capture("INR 5000 credited to A/C XX2222 from Sam UPI Ref 700002")
        let different = try all().first { $0.reference == "700002" }!
        precondition(different.kind == .credit && different.peerID == nil)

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
        precondition(received.name == "Asha" && received.kind == .credit && received.needsAttention)
        precondition(flat.balances(rows) == [2500,-2500] && ReturnBook(rows).cost(shared) == 3500)
        let options = Intelligence.repayments(received, groups: [trip,flat], items: rows)
        precondition(options.count == 2 && options[0].nameMatch && options[0].group.id == flat.id)
        try Intelligence.confirm(options[0], for: received, in: rows)
        try capture(payment, "Mail")
        let settled = try all()
        precondition(settled.count == rows.count && received.kind == .settlement && !received.needsAttention)
        precondition(flat.balances(settled) == [500,-500] && trip.balances(settled) == [4000,-4000])
        Intelligence.unlink(received, in: settled)
        precondition(received.kind == .credit && flat.balances(settled) == [2500,-2500])
        let odd = Payment("Largest", 999999999999)
        odd.shares = [333333333333, 666666666666]
        let adjustment = Payment("Partial", 123456789, kind: .refund)
        adjustment.originalID = odd.id
        precondition(ReturnBook([odd, adjustment]).shares(odd).reduce(0, +) == odd.amount - adjustment.amount)
        try capture("INR 800 debited from A/C XX1111 Ref 500001")
        try capture("INR 800 debited from A/C XX1111 to Zepto Ref 500001", "Email")
        try capture("INR 125 credited to A/C XX1111 Ref 500002")
        try capture("INR 125 refunded to A/C XX1111 Original Ref 500001 Ref 500002", "Email")
        let enriched = try all().filter { $0.reference.hasPrefix("5000") }
        let full = enriched.first { $0.reference == "500001" }!
        precondition(enriched.count == 2 && full.name == "Zepto" && full.category == "Groceries")
        precondition(ReturnBook(enriched).cost(full) == 67500)
        precondition(enriched.allSatisfy { $0.source == "SMS + Email" })
        for invalid in ["INR 600 refund initiated", "INR 50 reversal pending", "INR 20 not reversed"] {
            precondition((try? BankAlert.parse(invalid)) == nil)
        }
        let one = Payment("Shop A", 10000)
        let two = Payment("Shop B", 10000)
        one.orderID = "SAME"
        two.orderID = "SAME"
        let ambiguous = Payment("Refund", 1000, kind: .refund)
        ambiguous.orderID = "SAME"
        Intelligence.reconcile(ambiguous, in: [one,two,ambiguous])
        precondition(ambiguous.originalID == nil && ambiguous.needsAttention)
        let owed = Payment("Taxi", 10000)
        owed.groupID = trip.id
        owed.payer = 1
        owed.shares = [5000,5000]
        let sent = Payment("Asha", 5000)
        let outgoingMatch = Intelligence.repayments(sent, groups: [trip], items: [owed,sent])[0]
        try Intelligence.confirm(outgoingMatch, for: sent, in: [owed,sent])
        precondition(sent.personal == 0 && trip.balances([owed,sent]) == [0,0])
        Intelligence.unlink(sent, in: [owed,sent])
        precondition(sent.personal == 5000 && trip.balances([owed,sent]) == [-5000,5000])
        print("Passed refund matching, reversals, duplicate review, transfer pairing and group recognition.")
    }
}

extension LedgerChecks {
    @MainActor static func checkSpending() {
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
        precondition(open.previous.spent == 40000 && open.month.spent == 165000)
        precondition(open.review.count == 1 && open.review[0].id == duplicate.id)
        let closed = report(today, now: date(1, 4, 2027))
        precondition(!closed.current && closed.previous.spent == 70000)
        precondition(closed.month.spent == 150000 && closed.month.paid == 210000)
        precondition(closed.month.paid - closed.covered + closed.borrowed - closed.returned == closed.month.spent)
        precondition(closed.returned == 15000)
        for axis in SpendingAxis.allCases {
            let total = closed.rows(axis).reduce(Paise(0)) { $0 + $1.now.total }
            let expected: Paise = axis == .group ? 45000 : [.wallet,.method].contains(axis) ? 210000 : 150000
            precondition(total == expected)
        }
        let wallets = closed.rows(.wallet).filter { $0.now.total > 0 }
        precondition(wallets.count == 2 && wallets[0].now.total == 160000)
        let dining = closed.rows(.category).first { $0.id == "Dining" }!
        precondition(dining.now.count == 2 && dining.now.average == 45000 && dining.delta == 50000)
        precondition(dining.effects?.frequency == 40000 && dining.effects?.average == 10000)
        precondition(closed.rows(.merchant).first { $0.id == "merchant:zomato" }?.now.count == 2)
        precondition(closed.trend(for: dining).suffix(2).map(\.amount) == [40000,90000])
        precondition(closed.trend().count == 6 && closed.trend().last?.amount == closed.month.spent)
        let balances = closed.group(flat.id)
        precondition(balances.opening == 30000 && balances.share == 45000 && balances.funded == 75000)
        precondition(balances.received == 20000 && balances.closing == 40000)
        precondition(balances.closing == flat.balances(rows)[0])
        let empty = report(date(10,1), now: today)
        precondition(empty.month.spent == 0 && empty.highlight == nil && empty.rows(.category).isEmpty)
        let jan = report(date(1,4,2027), now: date(1,4,2027))
        precondition(jan.month.spent == 0 && jan.previous.purchases.isEmpty && jan.activity.count == 1)
        let settlementOnly = SpendingReport(today, payments: [old,repayment], groups: [flat], catalog: catalog, today: today)
        precondition(settlementOnly.activeRows(settlementOnly.rows(.group)).count == 1)
        precondition(settlementOnly.group(flat.id).closing == 10000 && settlementOnly.month.spent == 0)
        let march = report(date(3,31), now: date(3,31))
        precondition(march.comparisonPeriod == "February")
        print("Passed reporting windows, late returns, spending totals, purchase frequency, trends and group statements.")
    }
}

extension LedgerChecks {
    @MainActor static func checkGroups() throws {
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
        precondition(first.total == 270000 && first.members.map(\.closing) == [30000,0,-30000])
        precondition(first.simplified == [Transfer(from: 2, to: 0, amount: 30000)])
        precondition(first.direct == [Transfer(from: 1, to: 0, amount: 10000),
                                      Transfer(from: 2, to: 0, amount: 20000),
                                      Transfer(from: 2, to: 1, amount: 10000)])
        let dinner = first.entries.first { $0.name == "Dinner" }!
        var edit = BillDraft(group: flat, payment: dinner)
        edit.recipe.inputs[0] = "0"
        try edit.save(in: context)
        let changed = try GroupLedger(flat, payments: all())
        precondition(changed.members.map(\.closing) == [50000,-10000,-40000] && changed.entries.count == 3)
        edit.recipe.inputs[0] = "1"
        try edit.save(in: context)
        flat.directPayments = true
        let incoming = Payment("Asha", 10000, kind: .credit)
        let options = try Intelligence.repayments(incoming, groups: [flat], items: all())
        precondition(options.contains { $0.from == 1 && $0.limit == 10000 })
        let tooMuch = Transfer(from: 2, to: 0, amount: 20001)
        do {
            try flat.record(tooMuch, on: later, note: "", in: context)
            preconditionFailure("Overpayment was accepted")
        } catch is GroupError {}
        flat.directPayments = false
        try flat.record(Transfer(from: 2, to: 0, amount: 25000), on: later, note: "private record", in: context)
        let partial = try GroupLedger(flat, payments: all())
        precondition(partial.members.map(\.closing) == [5000,0,-5000])
        precondition(partial.direct == [Transfer(from: 1, to: 0, amount: 5000), Transfer(from: 2, to: 1, amount: 5000)])
        let old = try GroupLedger(flat, payments: all(), month: time)
        let statement = try GroupLedger(flat, payments: all(), month: later)
        precondition(old.simplified == first.simplified && statement.members[0].opening == 30000)
        precondition(statement.members[0].received == 25000 && statement.members[0].closing == 5000)
        precondition(!statement.summary(catalog: CategoryCatalog([]), detailed: true).contains("private record"))
        let month = try Month(later, all())
        precondition(month.spent == 0 && month.paid == 0)
        try flat.record(partial.plan[0], on: later, note: "", in: context)
        let settled = try GroupLedger(flat, payments: all())
        precondition(settled.direct.isEmpty && settled.simplified.isEmpty)
        let last = settled.entries.first { $0.kind == .settlement && $0.amount == 5000 }!
        try Ledger.save(context) { context.delete(last) }
        let undone = try GroupLedger(flat, payments: all())
        precondition(undone.plan == partial.plan)
        flat.members.append("Sam")
        flat.inactive = [1]
        let expanded = try GroupLedger(flat, payments: all())
        precondition(expanded.members.map(\.closing) == [5000,0,-5000,0])
        let existing = BillDraft(group: flat, payment: dinner)
        precondition(existing.shares == [20000,20000,20000,0])
        var draft = BillDraft(group: flat)
        draft.amount = "120"
        precondition(draft.shares == [4000,0,4000,4000])

        var recipe = BillRecipe(mode: .percent, inputs: ["33.33","33.33","33.34"])
        precondition(recipe.split(10001) == [3333,3333,3335])
        recipe.inputs = ["100","",""]
        precondition(recipe.split(101) == [101,0,0])
        recipe.inputs = ["10","10","10"]
        precondition(recipe.split(1000) == nil)
        recipe.mode = .exact
        recipe.inputs = ["50.10","", "49.90"]
        precondition(recipe.split(10000) == [5010,0,4990] && recipe.split(10001) == nil)
        recipe.mode = .weights
        recipe.inputs = ["1","2",""]
        precondition(recipe.split(10001) == [3334,6667,0])
        recipe.inputs = ["-1","0","1"]
        precondition(recipe.split(1000) == nil)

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
        precondition(bill.shares == [30000,35000,35000])
        try bill.save(in: context)
        let hotel = try all().first { $0.name == "Hotel" }!
        let reopened = BillDraft(group: trip, payment: hotel)
        precondition(reopened.recipe.lines.count == 2 && reopened.shares == bill.shares && reopened.paid == bill.paid)
        precondition(hotel.funded == 40000 && hotel.personal == 30000 && hotel.account?.id == card.id)
        let refund = Payment("Return", 10000, date: later, kind: .refund)
        try Intelligence.link(refund, to: hotel, in: [hotel,refund])
        let excess = Payment("Excess", 31000, date: later, kind: .refund)
        precondition(Intelligence.purchases(for: excess, in: [hotel,refund,excess]).isEmpty)
        let group = GroupLedger(trip, payments: [hotel,refund])
        precondition(group.members.map(\.closing) == [3000,28500,-31500])
        let report = SpendingReport(time, payments: [hotel,refund], groups: [trip], catalog: CategoryCatalog([]))
        precondition(report.month.paid == 40000 && report.month.spent == 27000)
        precondition(report.group(trip.id).closing == 3000 && report.covered == 10000 && report.returned == 3000)
        let purchase = Payment("rajesh@upi", 150000, date: time, category: "Health", wallet: "Bank 1234")
        context.insert(purchase)
        var split = BillDraft(group: trip, payment: purchase)
        split.amount = "600"
        try split.save(in: context)
        let linked = GroupLedger(trip, payments: [purchase])
        precondition(purchase.amount == 150000 && purchase.personal == 110000 && linked.total == 60000)
        let summary = linked.summary(catalog: CategoryCatalog([]), detailed: true)
        precondition(!summary.contains("rajesh") && !summary.contains("1234") && !summary.contains(purchase.amount.money))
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
                precondition(net.allSatisfy { $0 == 0 })
            }
        }
        print("Passed split modes, multiple payers, member changes, privacy, monthly carry, direct and simplified settlement and undo.")
    }
}

extension LedgerChecks {
    @MainActor static func checkWorkflow() throws {
        let store = try Ledger.makeStore(inMemory: true)
        let context = store.mainContext
        func events() throws -> [WalletRecord] { try context.fetch(FetchDescriptor<WalletRecord>()) }
        func payments() throws -> [Payment] { try context.fetch(FetchDescriptor<Payment>()) }
        let bank = WalletAccount(name: "Salary", kind: .bank, lastFour: "4321")
        let card = WalletAccount(name: "Travel", kind: .credit, lastFour: "9876")
        let group = SplitGroup(name: "Flat", others: ["Asha","Ravi"])
        let rule = PayeeRule(address: "test@upi", category: "Health", own: false)
        let catalog = try CategoryCatalog(context.fetch(FetchDescriptor<SpendingCategory>()))
        try Ledger.save(context) {
            context.insert(bank); context.insert(card); context.insert(group); context.insert(rule)
        }
        _ = try? Ledger.capture("OTP 432134 for INR 500 card payment", source: "SMS", in: context)
        let otp = try events()
        precondition(otp.isEmpty)
        _ = try Ledger.capture("INR 700 card transaction pending", source: "SMS", in: context)
        let failed = try events()
        precondition(failed.count == 1 && failed[0].kind == "unparsed" && failed[0].fingerprint != nil)
        _ = try Ledger.capture("INR 5000 debited from A/C XX4321 towards credit card bill Ref 112233", source: "SMS", in: context)
        _ = try Ledger.capture("Credit card payment of INR 5000 received on Card XX9876 Ref 112233", source: "Email", in: context)
        let bill = try payments()
        precondition(bill.count == 1 && bill[0].kind == .cardBill && bill[0].cardCounterpart == "Card ••9876")
        let secondBank = WalletAccount(name:"Savings", kind:.bank, lastFour:"8888")
        try Ledger.save(context) { context.insert(secondBank) }
        _ = try Ledger.capture("INR 850 transferred from A/C XX4321 to A/C XX8888 Ref 448891", source:"SMS", in:context)
        let transfer = try payments().first { $0.reference == "448891" }!
        precondition(transfer.kind == .transfer && transfer.funded == 0)
        let raw = "INR 2900 spent on card XX9876 at Amazon Ref 771177"
        _ = try Ledger.capture(raw, source: "SMS", in: context)
        let order = try payments().first { $0.reference == "771177" }!
        let month = SpendingReport.offset(.now, by: -2)
        let later = SpendingReport.offset(month, by: 1)
        let categories = [CategoryPart(key:"Shopping", amount:200000), CategoryPart(key:"Clothing", amount:100000)]
        try Ledger.save(context) {
            try order.revise(name:"Amazon corrected",amount:300000,date:month,method:"Card",notes:"Two, items",tags:["work"],categories:categories, expected:30000,items:[order])
        }
        _ = try Ledger.capture(raw, source: "Email", in: context)
        let posted = try payments()
        precondition(posted.count == 3 && order.amount == 300000 && order.importedAmount == 290000)
        precondition(order.notes == "Two, items" && order.tags == ["work"] && order.corrections!.count >= 3)
        do {
            try order.revise(name:"Wrong",amount:123,date:month,method:"Card",notes:"",tags:[],categories:categories,expected:nil,items:[order])
            preconditionFailure("Invalid split saved")
        } catch is GroupError {}
        precondition(order.name == "Amazon corrected")
        let plan = MonthlyPlan(day:31,category:"Shopping",payer:0,recipe:nil,recurring:true,reminder:true)
        let template = WalletRecord("plan","Amazon corrected",date:month,value:300000,data:try JSONEncoder().encode(plan))
        let feb = Month.calendar.date(from:DateComponents(year:2024,month:2,day:1))!
        precondition(Month.calendar.component(.day,from:template.due(feb)) == 29)
        context.insert(template)
        try context.save()
        precondition(template.matches(month, items:posted, records:[]).count == 1)
        try Ledger.save(context) { try template.resolve(month,with:order,context:context) }
        try Ledger.save(context) { try template.resolve(later,with:nil,context:context) }
        let states = try events()
        precondition(template.occurrence(month,items:posted,records:states)?.paymentID == order.id)
        precondition(template.occurrence(later,items:posted,records:states)?.title == "Skipped")
        var split = BillDraft(group:group,payment:order)
        split.amount = "3000"
        try split.save(in:context)
        try ClosedMonth.freeze(group,month:month,catalog:catalog,context:context)
        let frozen = try events().first { $0.kind == "closed" }!
        let text = frozen.snapshot!.detailed
        let refund = Payment("Refund",30000,date:later,kind:.refund)
        try Ledger.save(context) {
            context.insert(refund)
            try Intelligence.link(refund,to:order,in:posted+[refund])
        }
        let rows = try payments()
        var report = SpendingReport(month,payments:rows,groups:[group],catalog:catalog)
        precondition(report.month.spent == 90000 && report.month.paid == 300000)
        precondition(report.month.categories["Clothing"] == 30000 && report.rows(.category).first?.now.total == 60000)
        precondition(report.trend(for:report.rows(.category)[0]).last?.amount == 60000)
        report.paidBasis = true
        precondition(report.rows(.category).first?.now.total == 200000)
        report.paidBasis = false
        precondition(report.rows(.wallet).first?.now.total == 90000)
        precondition(frozen.snapshot?.detailed == text && frozen.snapshot?.balances == [200000,-100000,-100000])
        precondition(ClosedMonth.adjustments(frozen,group:group,payments:rows) == [-20000,10000,10000])
        try ClosedMonth.freeze(group,month:later,catalog:catalog,context:context)
        let next = try events().first { $0.kind == "closed" && $0.date == later }!
        precondition(next.snapshot?.predecessor == frozen.id && next.snapshot?.balances == [180000,-90000,-90000])
        precondition(ClosedMonth.adjustments(next,group:group,payments:rows) == [0,0,0])
        do {
            try ClosedMonth.freeze(group,month:month,catalog:catalog,context:context)
            preconditionFailure("Duplicate statement accepted")
        } catch is GroupError {}
        let file = try JSONEncoder().encode(WalletArchive(context))
        precondition(!String(decoding:file,as:UTF8.self).contains(raw))
        let csv = WalletArchive.csv(rows,catalog:catalog)
        precondition(csv.contains("Two, items") && csv.contains("Clothing") && !csv.contains(raw))
        let restore = try Ledger.makeStore(inMemory:true)
        let archive = try JSONDecoder().decode(WalletArchive.self,from:file)
        try archive.restore(restore.mainContext)
        try archive.restore(restore.mainContext)
        let saved = try restore.mainContext.fetch(FetchDescriptor<Payment>())
        let savedOrder = saved.first { $0.id == order.id }!
        precondition(saved.count == rows.count && savedOrder.account?.id == card.id && savedOrder.groupID == group.id)
        precondition(savedOrder.parts.count == 2 && Month(month,saved).spent == 90000)
        let restored = try WalletArchive(restore.mainContext)
        precondition(restored.rules.count == 1 && restored.records.count == archive.records.count)
        let empty = try Ledger.makeStore(inMemory:true)
        try WalletArchive(empty.mainContext).restore(restore.mainContext)
        let cleared = try WalletArchive(restore.mainContext)
        precondition(cleared.payments.isEmpty && cleared.groups.isEmpty && cleared.records.isEmpty && cleared.rules.isEmpty)
        print("Passed capture diagnostics, card repayment linkage, corrections, mixed spending, recurring matches, frozen group periods, backup restore and erase.")
    }
}
