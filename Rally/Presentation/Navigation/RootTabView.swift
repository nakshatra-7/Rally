import SwiftUI
import SwiftData

extension EnvironmentValues {
    @Entry var returnBook = ReturnBook([Payment]())
}

struct RootTabView: View {
    @Query private var categories: [SpendingCategory]
    @Query(sort: \Payment.date, order: .reverse) private var records: [Payment]
    private var payments: [Payment] { records.filter { $0.mergedIntoID == nil } }
    @Query(sort: \SplitGroup.name) private var groups: [SplitGroup]
    @Query(sort: \WalletRecord.date, order: .reverse) private var events: [WalletRecord]
    @State private var router = AppRouter()
    @State private var dismissed = false
    @Environment(\.scenePhase) private var phase
    var demo = false

    var body: some View {
        TabView(selection: $router.screen) {
            Tab("Home", systemImage: "house", value: .home) {
                NavigationStack {
                    HomeView(model: HomeViewModel(payments: payments, groups: groups, events: events),
                             demo: demo, router: $router, dismissed: $dismissed)
                        .navigationDestination(isPresented: $router.showBalances) { OutstandingView() }
                        .navigationTitle(demo ? "Sample wallet" : "Rally")
                        .toolbar { actions }
                }
            }
            Tab("Activity", systemImage: "list.bullet.rectangle", value: .activity) {
                NavigationStack {
                    ActivityView(payments: payments, review: $router.review)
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
        .sheet(item: $router.editor) { selected in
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
                Button("Import bank alert", systemImage: "message", action: { router.editor = .capture })
                Button("Add payment", systemImage: "plus", action: { router.editor = .manual })
                if !demo {
                    Button("Explore sample wallet", systemImage: "play.circle", action: { router.editor = .demo })
                }
            } label: { Image(systemName: "plus") }
            .accessibilityLabel("Add or import")
        }
    }

}
