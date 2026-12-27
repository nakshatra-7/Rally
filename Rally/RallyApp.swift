import SwiftUI
import SwiftData

extension EnvironmentValues {
    @Entry var returnBook = ReturnBook([])
}

@main
struct RallyApp: App {
    var body: some Scene {
        WindowGroup {
            if let store = Ledger.container {
                PrivateRally().modelContainer(store)
            } else {
                ContentUnavailableView("Ledger unavailable", systemImage: "lock", description: Text("Unlock your iPhone and reopen Rally."))
            }
        }
    }
}

enum Screen: Hashable { case home, activity, spending, groups }
enum Editor: String, Identifiable {
    case manual, capture, demo
    var id: String { rawValue }
}

struct RallyTabs: View {
    @Query private var categories: [SpendingCategory]
    @Query(sort: \Payment.date, order: .reverse) private var records: [Payment]
    private var payments: [Payment] { records.filter { $0.mergedIntoID == nil } }
    @Query(sort: \SplitGroup.name) private var groups: [SplitGroup]
    @Query(sort: \WalletRecord.date, order: .reverse) private var events: [WalletRecord]
    @State private var screen: Screen = .home
    @State private var editor: Editor?
    @State private var review = false
    @State private var showBalances = false
    @State private var dismissed = false
    @Environment(\.scenePhase) private var phase
    var demo = false

    private var pending: [Payment] { payments.filter(ReturnBook(payments).needsReview) }

    var body: some View {
        TabView(selection: $screen) {
            Tab("Home", systemImage: "house", value: .home) {
                NavigationStack {
                    home
                        .navigationDestination(isPresented: $showBalances) { OutstandingView() }
                        .navigationTitle(demo ? "Sample wallet" : "Rally")
                        .toolbar { actions }
                }
            }
            Tab("Activity", systemImage: "list.bullet.rectangle", value: .activity) {
                NavigationStack {
                    ActivityView(payments: payments, review: $review)
                        .toolbar { actions }
                }
            }
            Tab("Spending", systemImage: "chart.bar", value: .spending) {
                NavigationStack { SpendingView() }
            }
            Tab("Groups", systemImage: "person.2", value: .groups) {
                NavigationStack { GroupsView(groups: groups, payments: payments) }
            }
        }
        .tint(.jade)
        .sheet(item: $editor) { selected in
            switch selected {
            case .capture: CaptureView()
            case .manual: EntryView()
            case .demo: DemoView()
            }
        }
        .onChange(of: phase) { _, value in if value == .active { dismissed = false } }
        .environment(\.returnBook, ReturnBook(payments))
        .environment(\.categoryCatalog, CategoryCatalog(categories))
    }

    @ToolbarContentBuilder private var actions: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            NavigationLink { AccountsView() } label: {
                Label("Wallets", systemImage: "wallet.bifold")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            NavigationLink { CategoriesView() } label: { Label("Categories and rules", systemImage: "tag") }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                NavigationLink { ReviewCenter() } label: { Label("Review & reconcile", systemImage: "checklist") }
                NavigationLink { PlanList() } label: { Label("Recurring payments", systemImage: "repeat") }
                if !demo {
                    NavigationLink { RallySettings() } label: { Label("Settings", systemImage: "gearshape") }
                }
                Button("Import bank alert", systemImage: "message", action: { editor = .capture })
                Button("Add payment", systemImage: "plus", action: { editor = .manual })
                if !demo {
                    Button("Explore sample wallet", systemImage: "play.circle", action: { editor = .demo })
                }
            } label: { Image(systemName: "plus") }
            .accessibilityLabel("Add or import")
        }
    }

    private var home: some View {
        let month = Month(.now, payments)
        let nets = groups.map { $0.balances(payments)[0] }
        return List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Button { screen = .spending } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(month.name + " · My spending").font(.subheadline.weight(.medium))
                            Text(month.spent.money).font(.system(size: 40, weight: .semibold, design: .rounded)).minimumScaleFactor(0.55).lineLimit(1)
                            Text("\(month.paid.money) in purchases I paid for").font(.subheadline).opacity(0.85)
                        }
                    }.buttonStyle(.plain)
                    Divider().overlay(.white.opacity(0.35)).padding(.vertical, 6)
                    HStack {
                        Button { showBalances = true } label: { balance("Owed to me", nets.filter { $0 > 0 }.reduce(0, +)) }.buttonStyle(.plain)
                        Spacer()
                        Button { showBalances = true } label: { balance("I owe", -nets.filter { $0 < 0 }.reduce(0, +)) }.buttonStyle(.plain)
                    }
                }
                .foregroundStyle(.white).padding(21)
                .background(LinearGradient(colors: [.summaryStart, .summaryEnd], startPoint: .topLeading, endPoint: .bottomTrailing))
                .listRowInsets(EdgeInsets())
                NavigationLink {
                    List(month.purchases) { PaymentLink(item: $0) }.navigationTitle("Monthly purchases")
                } label: { Label("Purchases behind these totals", systemImage: "list.bullet") }
                NavigationLink { OutstandingView() } label: { Label("Balances & refunds", systemImage: "arrow.left.arrow.right") }
            }
            if !pending.isEmpty && !dismissed {
                HStack {
                    Button("Review \(pending.count) \(pending.count == 1 ? "payment" : "payments")") {
                        review = true
                        screen = .activity
                    }
                    Spacer()
                    Button("Later") { dismissed = true }.foregroundStyle(.secondary)
                }.buttonStyle(.borderless)
            }
            Section {
                NavigationLink { ReviewCenter() } label: {
                    let failures = events.filter { $0.kind == "unparsed" && !$0.resolved }.count
                    LabeledContent("Review & reconcile", value: failures == 0 ? "" : "\(failures) alerts")
                }
                NavigationLink { PlanList() } label: {
                    let due = events.filter { $0.plan?.recurring == true && !$0.resolved && $0.due(.now) <= Date.now &&
                        $0.occurrence(.now, items: payments, records: events) == nil }.count
                    LabeledContent("Recurring payments", value: due == 0 ? "" : "\(due) due")
                }
                if !demo { NavigationLink { RallySettings() } label: { Label("Settings", systemImage: "gearshape") } }
            } footer: {
                if let last = events.first(where: { $0.kind == "capture" }) {
                    Text("Last import · \(last.title) · \(last.date.formatted())")
                }
            }
            if payments.isEmpty {
                Section {
                    NavigationLink { AccountsView() } label: { Label("Manage wallets", systemImage: "wallet.bifold") }
                    Button { editor = .capture } label: {
                        Label("Set up automatic capture", systemImage: "bolt.fill")
                    }
                    Button { editor = .manual } label: { Label("Add a payment", systemImage: "plus.circle") }
                    if !demo {
                        Button { editor = .demo } label: { Label("Explore sample wallet", systemImage: "play.circle") }
                    }
                } header: { Text("Get started") } footer: {
                    Text("Import a bank alert or connect Shortcuts. Sample payments stay in a separate, temporary wallet.")
                }
            } else {
                Section {
                    ForEach(payments.prefix(5)) { payment in PaymentLink(item: payment) }
                    Button("All activity") { review = false; screen = .activity }
                } header: { Text("Recent activity") }
                Section {
                    let start = SpendingReport.start(of: .now)
                    let last = SpendingReport.offset(start, by: -1)
                    let finished = payments.contains { $0.date >= last && $0.date < start }
                    NavigationLink {
                        MonthlySummary(date: finished ? last : .now)
                    } label: {
                        Label("\(SpendingReport.label(finished ? last : .now, format: "MMMM")) summary", systemImage: "doc.text")
                    }
                    Button("Explore spending", systemImage: "chart.bar") { screen = .spending }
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

struct PaymentLink: View {
    @Bindable var item: Payment
    @Environment(\.categoryCatalog) private var catalog
    @Environment(\.returnBook) private var returns

    var body: some View {
        NavigationLink {
            PaymentDetail(item: item)
        } label: {
            HStack(spacing: 11) {
                Image(systemName: symbol)
                    .frame(width: 36, height: 36).background(tint.opacity(0.11), in: Circle())
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name).font(.body.weight(.medium)).lineLimit(1)
                    Text([catalog.title(item.label), item.method, item.account?.name ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 2)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(item.amount.money).font(.callout.weight(.semibold)).monospacedDigit()
                    if item.kind == .purchase && (item.groupID != nil || returns.returned(item) > 0) {
                        Text("Mine \(returns.cost(item).money)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.padding(.vertical, 4)
        }
    }

    private var tint: Color {
        item.kind == .purchase && !returns.needsReview(item) ? catalog[item.category]?.tint ?? .jade : .jade
    }

    private var symbol: String {
        if returns.needsReview(item) { return "questionmark" }
        if item.kind != .purchase { return "arrow.left.arrow.right" }
        return catalog[item.category]?.icon ?? "tag"
    }
}

struct ActivityView: View {
    @Environment(\.categoryCatalog) private var catalog
    @Environment(\.returnBook) private var returns
    let payments: [Payment]
    @Binding var review: Bool
    @State private var search = ""
    @State private var filters = ActivityFilters()
    @State private var filtering = false
    @State private var batch = false

    var body: some View {
        let matches = payments.filter { item in
            guard (!review || returns.needsReview(item)), filters.includes(item, catalog) else { return false }
            if search.isEmpty { return true }
            var fields = [item.name, item.wallet, item.walletLabel, item.method, item.source, item.reference, item.payeeID]
            fields += [item.account?.issuer ?? "", item.originalReference, item.orderID, item.notes ?? "", item.type]
            fields += item.categoryKeys.map(catalog.path) + (item.tags ?? [])
            return fields.joined(separator: " ").localizedCaseInsensitiveContains(search)
        }
        let days = Dictionary(grouping: matches) { Month.calendar.startOfDay(for: $0.date) }
        List {
            HStack {
                Button(filters.active ? "Filters on" : "Filters", systemImage: "line.3.horizontal.decrease.circle") { filtering = true }
                Spacer()
                Button("Batch edit") { batch = true }.disabled(matches.isEmpty)
            }.buttonStyle(.borderless)
            Toggle("Needs review only", isOn: $review)
            if days.isEmpty { Text(review ? "Nothing to review" : "No matching payments").foregroundStyle(.secondary) }
            ForEach(days.keys.sorted(by: >), id: \.self) { day in
                Section(day.formatted(date: .abbreviated, time: .omitted)) {
                    ForEach(days[day] ?? []) { PaymentLink(item: $0) }
                }
            }
        }.searchable(text: $search, prompt: "Payee, category, wallet or reference")
            .navigationTitle("Activity")
            .sheet(isPresented: $filtering) { FilterForm(filters: $filters) }
            .sheet(isPresented: $batch) { BatchReview(items: matches) }
    }
}

extension View {
    func issue(_ message: Binding<String?>) -> some View {
        alert("Couldn’t save", isPresented: Binding(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } })) {
            Button("OK") { message.wrappedValue = nil }
        } message: { Text(message.wrappedValue ?? "") }
    }
}
