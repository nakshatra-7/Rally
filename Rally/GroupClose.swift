import SwiftUI
import SwiftData

struct GroupClose: View {
    let group: SplitGroup
    @Environment(\.modelContext) private var context
    @Environment(\.categoryCatalog) private var catalog
    @Query(sort: \WalletRecord.date, order: .reverse) private var records: [WalletRecord]
    @Query(sort: \Payment.date, order: .reverse) private var payments: [Payment]
    @State private var month: Date
    @State private var reviewed = false
    @State private var confirm = false
    @State private var issue: String?
    @State private var detailed = false

    init(group: SplitGroup, month: Date) {
        self.group = group
        _month = State(initialValue: SpendingReport.start(of: month))
    }

    var body: some View {
        let date = SpendingReport.start(of: month)
        let history = records.filter { $0.owner == group.id && $0.kind == "closed" }
        let frozen = history.first { $0.date == date }?.snapshot
        let latest = history.first
        let ledger = GroupLedger(group, payments: payments, month: date)
        List {
            MonthNavigation(date: $month, payments: payments)
            if let frozen {
                Section {
                    Label("Finalized \(frozen.frozen.formatted())", systemImage: "lock.fill").foregroundStyle(Color.jade)
                    Toggle("Detailed statement", isOn: $detailed)
                    let text = detailed ? frozen.detailed : frozen.text
                    ShareLink(item: text) { Label("Share saved statement", systemImage: "square.and.arrow.up") }
                    Text(text).font(.subheadline).textSelection(.enabled)
                } footer: { Text("This copy is fixed. Changes to previous bills are reflected in the next open balance.") }
            } else if let latest, latest.date > date {
                Text("A later month has already been finalized. Use the saved statement for that period.")
            } else {
                checks(ledger, date: date)
                if let latest {
                    let changes = ClosedMonth.adjustments(latest, group: group, payments: payments)
                    Section {
                        ForEach(changes.indices, id: \.self) { i in
                            LabeledContent(group.members[i], value: changes[i].money)
                        }
                    } header: { Text("Corrections since \(SpendingReport.label(latest.date))") }
                    footer: { Text("These changes are already in the opening balance. They are listed once against the last saved statement.") }
                }
                Section {
                    ForEach(ledger.members.indices, id: \.self) { i in
                        let value = ledger.members[i]
                        VStack(alignment: .leading, spacing: 5) {
                            LabeledContent(group.members[i], value: balanceLabel(value.closing))
                            Text("Opening \(value.opening.money) · Paid \(value.paid.money) · Share \(value.share.money) · Sent \(value.sent.money) · Received \(value.received.money)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    DisclosureGroup("Preview detailed statement") {
                        Text(ledger.summary(catalog: catalog, detailed: true)).font(.footnote)
                    }
                    Toggle("I checked the bills and balances", isOn: $reviewed)
                    Button("Finalize statement", systemImage: "lock") { confirm = true }
                        .disabled(!reviewed || !missing(date).isEmpty)
                } header: { Text(group.name) } footer: {
                    Text("Finalize months in order. This saves a dated copy and closes all earlier periods. It never marks anyone as paid.")
                }
            }
            if !history.isEmpty {
                Section("Saved statements") {
                    ForEach(history) { entry in
                        Button(SpendingReport.label(entry.date)) { month = entry.date }
                    }
                }
            }
        }
        .navigationTitle("Month-end review").navigationBarTitleDisplayMode(.inline)
        .onChange(of: month) { reviewed = false }
        .confirmationDialog("Freeze \(SpendingReport.label(date))?", isPresented: $confirm) {
            Button("Finalize") {
                do { try ClosedMonth.freeze(group, month: date, catalog: catalog, context: context) }
                catch { issue = error.localizedDescription }
            }
        }.issue($issue)
    }

    private func missing(_ date: Date) -> [WalletRecord] {
        records.filter { $0.owner == group.id && $0.plan?.recurring == true && !$0.resolved &&
            SpendingReport.start(of: $0.date) <= date && $0.occurrence(date, items: payments, records: records) == nil }
    }

    private func checks(_ ledger: GroupLedger, date: Date) -> some View {
        let outstanding = ledger.entries.filter { ($0.expectedRefund ?? 0) > ledger.returns.returned($0) }
        let unconfirmed = records.filter { $0.kind == "unparsed" && !$0.resolved && SpendingReport.start(of: $0.date) == date }
        let pending = payments.filter { SpendingReport.start(of: $0.date) == date && ledger.returns.needsReview($0) }
        let absent = missing(date)
        return Section {
            NavigationLink { PlanList(group: group, date: date) } label: {
                LabeledContent("Missing recurring bills", value: "\(absent.count)")
            }
            ForEach(absent) { item in Text(item.title).font(.caption) }
            NavigationLink { ReviewCenter() } label: {
                LabeledContent("Wallet entries & alerts to review", value: "\(pending.count + unconfirmed.count)")
            }
            LabeledContent("Expected refunds", value: "\(outstanding.count)")
            ForEach(outstanding) { item in PaymentLink(item: item) }
            DisclosureGroup("Bills and repayments · \(ledger.entries.count)") {
                ForEach(ledger.entries) { item in PaymentLink(item: item) }
            }
        } header: { Text("Check this month") } footer: {
            if !absent.isEmpty { Text("Record, match or skip the missing recurring bills before finalizing.") }
        }
    }
}
