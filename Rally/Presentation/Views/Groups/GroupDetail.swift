import SwiftUI
import SwiftData

struct GroupDetail: View {
    let group: SplitGroup
    @Environment(\.modelContext) private var context
    @Query(sort: \Payment.date, order: .reverse) private var payments: [Payment]
    @Query private var snapshots: [WalletRecord]
    @State private var adding = false
    @State private var editing = false
    @State private var linking = false
    @State private var repayment: Transfer?
    @State private var period: Date?
    @State private var issue: String?

    private var periods: [Date] {
        let dates = payments.filter { $0.groupID == group.id }.map { SpendingReport.start(of: $0.date) }
        return Set(dates + [SpendingReport.start(of: .now)]).sorted(by: >)
    }

    var body: some View {
        let ledger = GroupLedger(group, payments: payments, month: period)
        let closed = snapshots.contains { $0.kind == "closed" && $0.owner == group.id && $0.date == period }
        List {
            Section {
                NavigationLink {
                    GroupClose(group: group, month: period ?? .now)
                } label: {
                    Label(closed ? "View finalized statement" : "Month-end review & statements", systemImage: "doc.text")
                }
                if !group.archived {
                    NavigationLink { PlanList(group: group, date: period ?? .now) } label: {
                        Label("Split templates & recurring bills", systemImage: "repeat")
                    }
                }
            } footer: {
                if closed { Text("The balances below reflect later corrections. Open the finalized statement to see the figures you shared.") }
            }
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Shared bills").font(.subheadline)
                        Spacer()
                        Menu {
                            Button("All activity") { period = nil }
                            ForEach(periods, id: \.self) { date in
                                Button(SpendingReport.label(date)) { period = date }
                            }
                        } label: {
                            Label(period.map { SpendingReport.label($0) } ?? "All activity", systemImage: "calendar")
                                .font(.subheadline.weight(.medium)).foregroundStyle(.white)
                        }.buttonStyle(.borderless)
                    }
                    Text(ledger.total.money).font(.largeTitle.bold()).minimumScaleFactor(0.5).lineLimit(1)
                    Divider().overlay(.white.opacity(0.3))
                    HStack {
                        metric("My share", ledger.members[0].share.money)
                        Spacer()
                        let closing = ledger.members[0].closing
                        metric(closing == 0 ? "Balance" : closing > 0 ? "I get" : "I owe", abs(closing).money)
                    }
                }.foregroundStyle(.white).padding(18).listRowInsets(EdgeInsets())
                    .listRowBackground(RallyTheme.summaryGradient)
                if !group.archived && period == nil {
                    Button("Add a bill", systemImage: "plus.circle") { adding = true }
                    Button("Split an existing payment", systemImage: "link") { linking = true }
                }
            }
            Section {
                ForEach(group.members.indices, id: \.self) { i in
                    let value = ledger.members[i]
                    DisclosureGroup {
                        if period != nil { LabeledContent("Opening balance", value: balanceLabel(value.opening)) }
                        LabeledContent("Paid for bills", value: value.paid.money)
                        LabeledContent("Share of bills", value: value.share.money)
                        LabeledContent("Repayments sent", value: value.sent.money)
                        LabeledContent("Repayments received", value: value.received.money)
                    } label: {
                        HStack {
                            Text(group.members[i])
                            if !group.isActive(i) { Text("Inactive").font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            Text(balanceLabel(value.closing)).monospacedDigit().fontWeight(.medium)
                        }
                    }
                }
            } header: { Text(period == nil ? "Balances" : "Closing balances") } footer: {
                Text("Balance = opening + paid − share + sent − received. Positive means money is due back.")
            }
            settlement(ledger)
            Section("Bills and repayments") {
                if ledger.entries.isEmpty { Text("No entries in this period.").foregroundStyle(.secondary) }
                ForEach(ledger.entries) { item in
                    NavigationLink { PaymentDetail(item: item) } label: {
                        GroupEntryRow(group: group, item: item, returns: ledger.returns)
                    }
                }
            }
            if !closed && (!ledger.entries.isEmpty || !ledger.plan.isEmpty) {
                NavigationLink { GroupShare(ledger: ledger) } label: {
                    Label("Preview and share summary", systemImage: "square.and.arrow.up")
                }
            }
        }
        .navigationTitle(group.name).navigationBarTitleDisplayMode(.inline)
        .listSectionSpacing(18)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Manage members", systemImage: "person.2") { editing = true }
                    Button(group.archived ? "Restore group" : "Archive group", systemImage: "archivebox") {
                        update { group.archived.toggle() }
                    }
                } label: { Label("Manage group", systemImage: "ellipsis.circle") }
            }
        }
        .sheet(isPresented: $adding) { BillEditor(group: group) }
        .sheet(isPresented: $editing) { GroupEditor(group: group) }
        .sheet(isPresented: $linking) { ExistingBillPicker(group: group) }
        .sheet(item: $repayment) { step in RepayView(group: group, transfer: step) }
        .issue($issue)
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).opacity(0.8)
            Text(value).font(.headline.monospacedDigit())
        }
    }

    private func settlement(_ ledger: GroupLedger) -> some View {
        Section {
            Picker("Settlement method", selection: Binding(get: { group.directPayments }, set: { direct in
                update { group.directPayments = direct }
            })) {
                Text("Simplified").tag(false)
                Text("Direct").tag(true)
            }.pickerStyle(.segmented)
            if ledger.plan.isEmpty {
                Label("All settled", systemImage: "checkmark.circle").foregroundStyle(Color.jade)
            }
            ForEach(ledger.plan) { step in
                Button {
                    repayment = step
                } label: {
                    HStack {
                        Text("\(group.members[step.from]) → \(group.members[step.to])")
                        Spacer()
                        Text(step.amount.money).monospacedDigit().fontWeight(.semibold)
                    }
                }.disabled(period != nil || group.archived)
            }
            if period != nil {
                Button("View current balances") { period = nil }
            } else if !group.archived && !ledger.plan.isEmpty && !group.directPayments {
                Button("Choose another pair", systemImage: "arrow.left.arrow.right") {
                    repayment = ledger.plan.first
                }
            }
        } header: { Text(period == nil ? "Settle up" : "At the end of this period") } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text(group.directPayments ?
                    "Direct offsets what each pair owes from individual bills and repayments. Closed loops cancel." :
                    "Simplified matches the largest amount owed with the largest amount due. You may repay someone who covered a different bill.")
                if period != nil { Text("Payments made later are excluded. Use current balances to record a repayment.") }
                else if !group.archived { Text("Tap a payment to record it in full or in part. This app does not move money.") }
            }
        }
    }

    private func update(_ changes: () -> Void) {
        do { try Ledger.save(context, changes: changes) }
        catch { issue = error.localizedDescription }
    }
}

private struct GroupEntryRow: View {
    let group: SplitGroup
    let item: Payment
    let returns: ReturnBook
    var body: some View {
        let shares = returns.shares(item)
        let paid = returns.funding(item, shares: shares)
        let payers = paid.indices.filter { paid[$0] > 0 }.map { group.members[$0] }
        VStack(alignment: .leading, spacing: 5) {
            if let to = item.receiver {
                LabeledContent("\(group.members[item.payer]) → \(group.members[to])", value: item.amount.money)
                Text("Repayment · \(SpendingReport.label(item.date, format: "d MMM"))")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                LabeledContent(item.name, value: shares.reduce(0, +).money)
                Text("\(payers.isEmpty ? "Returned" : payers.joined(separator: " + ")) · \(SpendingReport.label(item.date, format: "d MMM")) · My share \((shares.first ?? 0).money)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct GroupShare: View {
    @Environment(\.categoryCatalog) private var catalog
    let ledger: GroupLedger
    @State private var detailed = false
    var body: some View {
        let summary = ledger.summary(catalog: catalog, detailed: detailed)
        List {
            Section {
                Toggle("Include bills and repayments", isOn: $detailed)
                ShareLink(item: summary) { Label("Share summary", systemImage: "square.and.arrow.up") }
            } footer: { Text("Only the text below is shared. Personal portions, wallet details and private notes stay out.") }
            Text(summary).font(.subheadline).textSelection(.enabled)
        }.navigationTitle("Share preview").navigationBarTitleDisplayMode(.inline)
    }
}

private struct ExistingBillPicker: View {
    let group: SplitGroup
    @Query(sort: \Payment.date, order: .reverse) private var payments: [Payment]
    @State private var search = ""
    @State private var selected: Payment?
    @Environment(\.dismiss) private var close
    var body: some View {
        let book = ReturnBook(payments)
        let items = payments.filter {
            $0.kind == .purchase && $0.freeToMatch && $0.method != "Group" && book.outstanding($0) > 0 &&
            (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.walletLabel.localizedCaseInsensitiveContains(search))
        }
        NavigationStack {
            List(items) { item in
                Button { selected = item } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent(item.name, value: item.amount.money)
                        Text("\(item.walletLabel) · \(item.date.formatted())").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.overlay { if items.isEmpty { ContentUnavailableView("No matching purchases", systemImage: "tray") } }
            .navigationTitle("Select a purchase").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "Payee or wallet")
            .toolbar { Button("Cancel") { close() } }
            .sheet(item: $selected, onDismiss: {
                if let id = lastID, payments.contains(where: { $0.id == id && $0.groupID == group.id }) { close() }
            }) { item in BillEditor(group: group, payment: item).onAppear { lastID = item.id } }
        }
    }
    @State private var lastID: UUID?
}
