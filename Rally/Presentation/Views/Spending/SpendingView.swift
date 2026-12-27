import SwiftUI
import SwiftData

struct SpendingView: View {
    private var source = ReportSource()
    @State private var date = Date.now
    @State private var axis = SpendingAxis.category
    @State private var paid = false
    @State private var showChanges = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let report = source.report(date, paid: paid)
        let rows = report.rows(axis)
        List {
            MonthNavigation(date: $date, payments: source.payments)
            Section {
                SpendingHero(report: source.report(date))
                SpendingEquation(report: report)
            }
            Section {
                HistoryBars(points: report.trend(), current: report.current) { date = $0 }
            }
            Section {
                HStack {
                    Menu {
                        Picker("Breakdown", selection: $axis) {
                            ForEach(SpendingAxis.allCases) { Text($0.rawValue).tag($0) }
                        }
                    } label: {
                        Label(axis.rawValue, systemImage: "chevron.up.chevron.down")
                            .font(.headline).foregroundStyle(Color.jade)
                    }.buttonStyle(.borderless)
                    Spacer()
                    Text(rows.reduce(Paise(0)) { $0 + $1.now.total }.money).font(.headline.monospacedDigit())
                }
                Picker("Amounts", selection: $paid) {
                    Text("My share").tag(false)
                    Text("I funded").tag(true)
                }.pickerStyle(.segmented)
                if !report.previous.purchases.isEmpty {
                    Picker("Order", selection: $showChanges) {
                        Text("Most spent").tag(false)
                        Text("Biggest changes").tag(true)
                    }.pickerStyle(.segmented)
                }
                breakdown(rows, report: report)
            } header: { Text(paid ? "Purchases I funded" : "My spending after returns") } footer: {
                if paid && axis != .group {
                    Text("Includes purchases you funded for others. Card bills, repayments and transfers are excluded. Returns are shown separately.")
                } else if axis == .group {
                    Text("Group totals cover shared amounts after returns. Open a group to see repayments and balances.")
                }
            }
            NavigationLink { OutstandingView() } label: { Label("Balances & expected refunds", systemImage: "clock") }
            if !report.activity.isEmpty {
                Section {
                    NavigationLink { MonthlySummary(date: report.start) } label: {
                        Label("Monthly summary & PDF", systemImage: "doc.text")
                    }
                    if !report.review.isEmpty {
                        NavigationLink("Review \(report.review.count) entries") {
                            List(report.review) { PaymentLink(item: $0) }.navigationTitle("Needs review")
                        }
                    }
                }
            }
        }
        .listSectionSpacing(16).contentMargins(.top, 8, for: .scrollContent)
        .navigationTitle("Spending").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink { CategoriesView() } label: { Label("Categories and rules", systemImage: "tag") }
            }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { AccountsView() } label: { Label("Wallets", systemImage: "wallet.bifold") }
            }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { MonthlySummary(date: report.start) } label: {
                    Label("Monthly summary", systemImage: "doc.text")
                }
            }
        }
        .onChange(of: phase) { _, new in
            if new == .active && report.current { date = .now }
        }
    }

    @ViewBuilder private func breakdown(_ rows: [SpendingRow], report: SpendingReport) -> some View {
        let compare = !report.previous.purchases.isEmpty
        let changes = showChanges && compare
        let displayed = changes ? rows.sorted { abs($0.delta) > abs($1.delta) } :
            report.activeRows(rows)
        let maximum = max(1, displayed.first.map { changes ? abs($0.delta) : $0.now.total } ?? 0)
        if displayed.isEmpty {
            ContentUnavailableView("No \(axis == .group ? "shared bills" : "spending")", systemImage: "calendar",
                                   description: Text("Choose another month or breakdown."))
        }
        ForEach(displayed) { row in
            NavigationLink {
                SpendingDetails(date: report.start, axis: row.axis, key: row.id, paid: paid)
            } label: {
                SpendingLine(row: row, maximum: maximum, changes: changes, compare: compare)
            }
        }
    }
}

private struct SpendingLine: View {
    @Environment(\.categoryCatalog) private var catalog
    let row: SpendingRow
    let maximum: Paise
    let changes: Bool
    let compare: Bool
    private var icon: String {
        switch row.axis {
        case .category: catalog[row.id]?.icon ?? "tag"
        case .group: "person.2"
        case .merchant: "storefront"
        case .wallet: "wallet.bifold"
        case .method: "arrow.left.arrow.right"
        }
    }
    var body: some View {
        let value = changes ? abs(row.delta) : row.now.total
        let tint = row.axis == .category ? catalog[row.id]?.tint ?? Color.jade : Color.jade
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(tint).frame(width: 35, height: 35)
                .background(tint.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 6) {
                LabeledContent(row.title, value: row.now.total.money).font(.subheadline.weight(.semibold))
                ProgressView(value: Double(value), total: Double(maximum)).tint(tint)
                if compare {
                    Text(row.delta == 0 ? "Unchanged" : "\(abs(row.delta).money) \(row.delta > 0 ? "more" : "less")")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }.padding(.vertical, 4)
    }
}
