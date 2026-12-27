import SwiftUI
import SwiftData

struct DemoView: View {
    @Environment(\.dismiss) private var close
    @State private var store: ModelContainer?
    @State private var failure: String?
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Temporary sample data").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Exit demo") { close() }
            }.padding(.horizontal).padding(.top)
            if let store { RootTabView(demo: true).modelContainer(store) }
            else if let failure { Text(failure) }
            else { ProgressView() }
        }.task {
            guard store == nil else { return }
            do { store = try Self.sample() }
            catch { failure = error.localizedDescription }
        }
    }

    @MainActor static func sample() throws -> ModelContainer {
        let store = try Ledger.makeStore(inMemory: true)
        let context = store.mainContext
        let delivery = SpendingCategory("Food delivery", parent: "Dining", icon: "fork.knife", color: "Orange")
        context.insert(delivery)
        context.insert(PayeeRule(address: RuleKind.merchant.key("Zomato"), category: delivery.key, own: false))
        let flat = SplitGroup(name: "Flat", others: ["Asha", "Ravi"])
        context.insert(flat)
        let accounts = [
            WalletAccount(name: "Everyday", kind: .credit, issuer: "HDFC", lastFour: "1234"),
            WalletAccount(name: "Savings", kind: .bank, lastFour: "7890"),
            WalletAccount(name: "Shopping", kind: .credit, issuer: "HSBC", lastFour: "4567"),
            WalletAccount(name: "Salary", kind: .bank, lastFour: "7654")
        ]
        for account in accounts { context.insert(account) }
        let items = [
            Payment("Blinkit", 120000, category: "Groceries", method: "Card", wallet: "HDFC ••1234"),
            Payment("Zepto", 45000, category: "Groceries", wallet: "Bank ••7890"),
            Payment("Zomato", 35000, category: delivery.key, method: "Card", wallet: "HDFC ••1234"),
            Payment("Amazon", 150000, category: "Shopping", method: "Card", wallet: "HSBC ••4567"),
            Payment("Rajesh Kumar", 25000, wallet: "Bank ••7890", payeeID: "rajesh@upi")
        ]
        items[0].groupID = flat.id
        items[0].shares = [40000, 40000, 40000]
        for item in items {
            item.account = WalletAccount.match(item, in: accounts)
            context.insert(item)
        }
        // Keep the current month's matching examples separate from the historical trend.
        for (index, groceries) in [42000, 103000, 64000, 82000, 59000].enumerated() {
            let day = SpendingReport.offset(.now, by: index - 5)
            let prior = [
                Payment("Blinkit", Paise(groceries), date: day, category: "Groceries", method: "Card"),
                Payment("Amazon", index == 4 ? 95000 : 54000, date: day, category: "Shopping", method: "Card"),
                Payment("Zomato", 35000, date: day, category: delivery.key, method: "Card")
            ]
            for payment in prior {
                context.insert(payment)
                payment.account = payment.name == "Amazon" ? accounts[2] : accounts[0]
            }
            if index == 4 {
                let extra = Payment("Zomato", 35000, date: day, category: delivery.key, method: "Card")
                context.insert(extra)
                extra.account = accounts[0]
            }
        }
        // A second group shows the difference between direct and simplified payments.
        let trip = SplitGroup(name: "Goa trip", others: ["Leena", "Dev"])
        trip.shareName = "Sam"
        context.insert(trip)
        let tripDay = SpendingReport.offset(.now, by: -6)
        for (i, name) in ["Groceries", "Taxi", "Dinner"].enumerated() {
            let bill = Payment(name, [120000, 90000, 60000][i], date: tripDay,
                               category: ["Groceries", "Transport", "Dining"][i], method: "Group")
            bill.payer = i
            bill.groupID = trip.id
            bill.shares = Split.divide(bill.amount, weights: [1, 1, 1])!
            context.insert(bill)
        }
        // Exercise the same matching and review paths as the real wallet.
        items[3].reference = "DEMO1001"
        try context.save()
        let alerts = [
            ("INR 250 refunded to Card XX4567 Original Ref DEMO1001 Ref DEMO1002", "Email"),
            ("INR 180 spent on Card XX1234 at Corner Shop Ref DEMO1003", "SMS"),
            ("INR 180 reversed on Card XX1234 Original Ref DEMO1003 Ref DEMO1004", "Email"),
            ("INR 500 debited from A/C XX7654 UPI Ref DEMO1007", "SMS"),
            ("INR 500 credited to A/C XX7890 UPI Ref DEMO1007", "Email"),
            ("INR 95 spent on Card XX1234 at Zepto Ref DEMO1005", "SMS"),
            ("INR 95 spent on Card XX1234 at Zepto", "Email"),
            ("INR 400 credited to A/C XX7890 from Asha via UPI Ref DEMO1006", "SMS")
        ]
        for (text, source) in alerts {
            _ = try Ledger.capture(text, source: source, in: context)
        }
        return store
    }
}
