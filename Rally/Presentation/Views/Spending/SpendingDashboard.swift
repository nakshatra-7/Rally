import SwiftUI
import SwiftData

struct ReportSource: DynamicProperty {
    @Query(sort: \Payment.date, order: .reverse) var payments: [Payment]
    @Query var groups: [SplitGroup]
    @Environment(\.categoryCatalog) var catalog

    func report(_ date: Date, paid: Bool? = nil) -> SpendingReport {
        var report = SpendingReport(date, payments: payments, groups: groups, catalog: catalog)
        report.paidBasis = paid
        return report
    }
}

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

struct MonthNavigation: View {
    @Binding var date: Date
    let payments: [Payment]

    var body: some View {
        let start = SpendingReport.start(of: date)
        let now = SpendingReport.start(of: .now)
        HStack {
            Button { date = SpendingReport.offset(start, by: -1) } label: {
                Image(systemName: "chevron.left").frame(width: 38, height: 40)
            }.accessibilityLabel("Previous month")
            Spacer()
            Menu {
                Button("This month") { date = now }
                let dates = Set(payments.map { SpendingReport.start(of: $0.date) })
                ForEach(dates.filter { $0 < now }.sorted(by: >), id: \.self) { month in
                    Button(SpendingReport.label(month)) { date = month }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(SpendingReport.label(start)).font(.headline).foregroundStyle(.primary)
                    Image(systemName: "chevron.down").font(.caption)
                }
            }
            Spacer()
            Button { date = SpendingReport.offset(start, by: 1) } label: {
                Image(systemName: "chevron.right").frame(width: 38, height: 40)
            }.disabled(start >= now).accessibilityLabel("Next month")
        }
        .buttonStyle(.borderless).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
    }
}

struct SpendingHero: View {
    let report: SpendingReport

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("My spending").font(.subheadline.weight(.medium))
                Spacer()
                Text(report.period).font(.caption).opacity(0.85)
            }
            Text(report.month.spent.money).font(.system(.largeTitle, design: .rounded, weight: .bold))
                .monospacedDigit().minimumScaleFactor(0.55).lineLimit(1)
            Text(report.comparison).font(.subheadline).opacity(0.9)
            if let insight = report.highlight {
                Divider().overlay(.white.opacity(0.3)).padding(.vertical, 5)
                Text(insight).font(.subheadline.weight(.medium))
            }
        }.padding(19).foregroundStyle(.white)
            .listRowInsets(EdgeInsets())
            .listRowBackground(LinearGradient(colors: [.summaryStart, .summaryEnd], startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}

struct SpendingEquation: View {
    let report: SpendingReport
    var body: some View {
        DisclosureGroup("Why I paid \(report.month.paid.money)") {
            LabeledContent("Purchases I funded", value: report.month.paid.money)
            LabeledContent("Others’ shares I covered", value: "− " + report.covered.money)
            LabeledContent("My shares others covered", value: "+ " + report.borrowed.money)
            LabeledContent("My refunds and reversals", value: "− " + report.returned.money)
            LabeledContent("My spending", value: report.month.spent.money).bold()
            Text("Linked returns adjust the original purchase month. Repayments affect group balances only.")
                .font(.caption).foregroundStyle(.secondary)
        }.font(.subheadline).monospacedDigit()
    }
}

struct HistoryBars: View {
    let points: [MonthPoint]
    let current: Bool
    var select: ((Date) -> Void)?

    var body: some View {
        let peak = max(1, points.map(\.amount).max() ?? 1)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Six months").font(.headline)
                Spacer()
                if current { Text("Final bar through today").font(.caption).foregroundStyle(.secondary) }
            }
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(points) { point in
                    let selected = point.id == points.last?.id
                    Button { select?(point.id) } label: {
                        VStack(spacing: 6) {
                            Text(point.recorded ? compact(point.amount) : "–")
                                .font(.caption2.monospacedDigit()).minimumScaleFactor(0.65).lineLimit(1)
                            RoundedRectangle(cornerRadius: 5)
                                .fill(Color.jade.opacity(selected ? 1 : 0.35))
                                .frame(height: max(3, 62 * CGFloat(point.amount) / CGFloat(peak)))
                                .padding(.horizontal, 3)
                            Text(point.label).font(.caption.weight(selected ? .bold : .regular))
                        }.frame(maxWidth: .infinity).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).disabled(select == nil)
                    .accessibilityLabel(SpendingReport.label(point.id))
                    .accessibilityValue(point.recorded ? point.amount.money : "No purchases")
                }
            }
        }.padding(.vertical, 6)
    }

    private func compact(_ amount: Paise) -> String {
        if amount >= 10000000 { return String(format: "₹%.1fL", Double(amount) / 10000000) }
        if amount >= 100000 { return String(format: "₹%.1fk", Double(amount) / 100000) }
        return amount.money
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
