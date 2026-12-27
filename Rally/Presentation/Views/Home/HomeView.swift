import SwiftUI
import SwiftData

struct HomeView: View {
    let model: HomeViewModel
    let demo: Bool
    @Binding var router: AppRouter
    @Binding var dismissed: Bool

    var body: some View {
        let month = model.month
        let payments = model.payments
        let pending = model.pending
        return List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Button { router.screen = .spending } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(month.name + " · My spending").font(.subheadline.weight(.medium))
                            Text(month.spent.money).font(.system(size: 40, weight: .semibold, design: .rounded)).minimumScaleFactor(0.55).lineLimit(1)
                            Text("\(month.paid.money) in purchases I paid for").font(.subheadline).opacity(0.85)
                        }
                    }.buttonStyle(.plain)
                    Divider().overlay(.white.opacity(0.35)).padding(.vertical, 6)
                    HStack {
                        Button { router.showBalances = true } label: { balance("Owed to me", model.owed) }.buttonStyle(.plain)
                        Spacer()
                        Button { router.showBalances = true } label: { balance("I owe", model.owing) }.buttonStyle(.plain)
                    }
                }
                .foregroundStyle(.white).padding(21)
                .background(RallyTheme.summaryGradient)
                .listRowInsets(EdgeInsets())
                NavigationLink {
                    List(month.purchases) { PaymentLink(item: $0) }.navigationTitle("Monthly purchases")
                } label: { Label("Purchases behind these totals", systemImage: "list.bullet") }
                NavigationLink { OutstandingView() } label: { Label("Balances & refunds", systemImage: "arrow.left.arrow.right") }
            }
            if !pending.isEmpty && !dismissed {
                HStack {
                    Button("Review \(pending.count) \(pending.count == 1 ? "payment" : "payments")") {
                        router.showActivity(needsReview: true)
                    }
                    Spacer()
                    Button("Later") { dismissed = true }.foregroundStyle(.secondary)
                }.buttonStyle(.borderless)
            }
            Section {
                NavigationLink { ReviewCenter() } label: {
                    let failures = model.unconfirmed
                    LabeledContent("Review & reconcile", value: failures == 0 ? "" : "\(failures) alerts")
                }
                NavigationLink { PlanList() } label: {
                    let due = model.due
                    LabeledContent("Recurring payments", value: due == 0 ? "" : "\(due) due")
                }
                if !demo { NavigationLink { RallySettings() } label: { Label("Settings", systemImage: "gearshape") } }
            } footer: {
                if let last = model.events.first(where: { $0.kind == "capture" }) {
                    Text("Last import · \(last.title) · \(last.date.formatted())")
                }
            }
            if payments.isEmpty {
                Section {
                    NavigationLink { AccountsView() } label: { Label("Manage wallets", systemImage: "wallet.bifold") }
                    Button { router.editor = .capture } label: {
                        Label("Set up automatic capture", systemImage: "bolt.fill")
                    }
                    Button { router.editor = .manual } label: { Label("Add a payment", systemImage: "plus.circle") }
                    if !demo {
                        Button { router.editor = .demo } label: { Label("Explore sample wallet", systemImage: "play.circle") }
                    }
                } header: { Text("Get started") } footer: {
                    Text("Import a bank alert or connect Shortcuts. Sample payments stay in a separate, temporary wallet.")
                }
            } else {
                Section {
                    ForEach(payments.prefix(5)) { payment in PaymentLink(item: payment) }
                    Button("All activity") { router.showActivity(needsReview: false) }
                } header: { Text("Recent activity") }
                Section {
                    NavigationLink {
                        MonthlySummary(date: model.summaryDate)
                    } label: {
                        Label("\(SpendingReport.label(model.summaryDate, format: "MMMM")) summary", systemImage: "doc.text")
                    }
                    Button("Explore spending", systemImage: "chart.bar") { router.screen = .spending }
                }
            }
        }
    }

    private func balance(_ title: String, _ value: Paise) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).opacity(0.8)
            Text(value.money).font(.headline).monospacedDigit()
        }
    }
}
