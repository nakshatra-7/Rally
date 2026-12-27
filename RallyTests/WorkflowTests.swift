import XCTest
import SwiftData
@testable import Wallet

final class WorkflowTests: XCTestCase {
    @MainActor func testWorkflow() async throws {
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
        XCTAssert(otp.isEmpty)
        _ = try Ledger.capture("INR 700 card transaction pending", source: "SMS", in: context)
        let failed = try events()
        XCTAssert(failed.count == 1 && failed[0].kind == "unparsed" && failed[0].fingerprint != nil)
        _ = try Ledger.capture("INR 5000 debited from A/C XX4321 towards credit card bill Ref 112233", source: "SMS", in: context)
        _ = try Ledger.capture("Credit card payment of INR 5000 received on Card XX9876 Ref 112233", source: "Email", in: context)
        let bill = try payments()
        XCTAssert(bill.count == 1 && bill[0].kind == .cardBill && bill[0].cardCounterpart == "Card ••9876")
        let secondBank = WalletAccount(name:"Savings", kind:.bank, lastFour:"8888")
        try Ledger.save(context) { context.insert(secondBank) }
        _ = try Ledger.capture("INR 850 transferred from A/C XX4321 to A/C XX8888 Ref 448891", source:"SMS", in:context)
        let transfer = try payments().first { $0.reference == "448891" }!
        XCTAssert(transfer.kind == .transfer && transfer.funded == 0)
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
        XCTAssert(posted.count == 3 && order.amount == 300000 && order.importedAmount == 290000)
        XCTAssert(order.notes == "Two, items" && order.tags == ["work"] && order.corrections!.count >= 3)
        do {
            try order.revise(name:"Wrong",amount:123,date:month,method:"Card",notes:"",tags:[],categories:categories,expected:nil,items:[order])
            XCTFail("Invalid split saved")
        } catch is GroupError {}
        XCTAssert(order.name == "Amazon corrected")
        let plan = MonthlyPlan(day:31,category:"Shopping",payer:0,recipe:nil,recurring:true,reminder:true)
        let template = WalletRecord("plan","Amazon corrected",date:month,value:300000,data:try JSONEncoder().encode(plan))
        let feb = Month.calendar.date(from:DateComponents(year:2024,month:2,day:1))!
        XCTAssert(Month.calendar.component(.day,from:template.due(feb)) == 29)
        context.insert(template)
        try context.save()
        XCTAssert(template.matches(month, items:posted, records:[]).count == 1)
        try Ledger.save(context) { try template.resolve(month,with:order,context:context) }
        try Ledger.save(context) { try template.resolve(later,with:nil,context:context) }
        let states = try events()
        XCTAssert(template.occurrence(month,items:posted,records:states)?.paymentID == order.id)
        XCTAssert(template.occurrence(later,items:posted,records:states)?.title == "Skipped")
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
        XCTAssert(report.month.spent == 90000 && report.month.paid == 300000)
        XCTAssert(report.month.categories["Clothing"] == 30000 && report.rows(.category).first?.now.total == 60000)
        XCTAssert(report.trend(for:report.rows(.category)[0]).last?.amount == 60000)
        report.paidBasis = true
        XCTAssert(report.rows(.category).first?.now.total == 200000)
        report.paidBasis = false
        XCTAssert(report.rows(.wallet).first?.now.total == 90000)
        XCTAssert(frozen.snapshot?.detailed == text && frozen.snapshot?.balances == [200000,-100000,-100000])
        XCTAssert(ClosedMonth.adjustments(frozen,group:group,payments:rows) == [-20000,10000,10000])
        try ClosedMonth.freeze(group,month:later,catalog:catalog,context:context)
        let next = try events().first { $0.kind == "closed" && $0.date == later }!
        XCTAssert(next.snapshot?.predecessor == frozen.id && next.snapshot?.balances == [180000,-90000,-90000])
        XCTAssert(ClosedMonth.adjustments(next,group:group,payments:rows) == [0,0,0])
        do {
            try ClosedMonth.freeze(group,month:month,catalog:catalog,context:context)
            XCTFail("Duplicate statement accepted")
        } catch is GroupError {}
        let file = try JSONEncoder().encode(WalletArchive(context))
        XCTAssert(!String(decoding:file,as:UTF8.self).contains(raw))
        let csv = WalletArchive.csv(rows,catalog:catalog)
        XCTAssert(csv.contains("Two, items") && csv.contains("Clothing") && !csv.contains(raw))
        let restore = try Ledger.makeStore(inMemory:true)
        let archive = try JSONDecoder().decode(WalletArchive.self,from:file)
        try archive.restore(restore.mainContext)
        try archive.restore(restore.mainContext)
        let saved = try restore.mainContext.fetch(FetchDescriptor<Payment>())
        let savedOrder = saved.first { $0.id == order.id }!
        XCTAssert(saved.count == rows.count && savedOrder.account?.id == card.id && savedOrder.groupID == group.id)
        XCTAssert(savedOrder.parts.count == 2 && Month(month,saved).spent == 90000)
        let restored = try WalletArchive(restore.mainContext)
        XCTAssert(restored.rules.count == 1 && restored.records.count == archive.records.count)
        let empty = try Ledger.makeStore(inMemory:true)
        try WalletArchive(empty.mainContext).restore(restore.mainContext)
        let cleared = try WalletArchive(restore.mainContext)
        XCTAssert(cleared.payments.isEmpty && cleared.groups.isEmpty && cleared.records.isEmpty && cleared.rules.isEmpty)

    }
}
