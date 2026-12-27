import SwiftUI
import SwiftData

struct MatchSections: View {
    let item: Payment
    let payments: [Payment]
    let groups: [SplitGroup]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var close
    @State private var issue: String?
    @State private var selection: RepaymentMatch?
    @State private var choosingPurchase = false

    var body: some View {
        Group {
            duplicates
            if let peer = payments.first(where: { $0.id == item.peerID }) {
                Section {
                    LabeledContent(item.event == .credit ? "From" : "To", value: peer.walletLabel)
                    Button("Unlink transfer") { unlink() }
                } header: { Text("Self-transfer") } footer: {
                    Text("Both wallets show the same amount and reference. Neither entry counts as spending.")
                }
            }
            if let purchase = payments.first(where: { $0.id == item.originalID }) {
                Section("Original purchase") {
                    Text("\(purchase.name) · \(purchase.amount.money)")
                    Text(purchase.date.formatted(date: .long, time: .omitted)).foregroundStyle(.secondary)
                    Button("Unlink \(item.type.lowercased())") { unlink() }
                }
            }
            if item.kind == .settlement && item.previousType != nil {
                Button("Undo group repayment") { unlink() }
            }
            if item.freeToMatch {
                repaymentOptions
                if item.kind.isReturn || item.kind == .credit {
                    Section {
                        Button(item.kind == .reversal ? "Link reversal to purchase" : "Link as refund") {
                            choosingPurchase = true
                        }
                        if item.kind == .credit {
                            Button(item.reviewedCredit ? "Return to review" : "Keep as incoming payment") {
                                update { item.reviewedCredit.toggle() }
                            }
                        }
                    } footer: {
                        Text("Linked returns reduce spending in the purchase month. Shared bills are adjusted proportionally.")
                    }
                }
            }
        }
        .issue($issue)
        .sheet(isPresented: $choosingPurchase) { PurchaseChooser(item: item, payments: payments) }
        .confirmationDialog("Confirm group repayment", isPresented: Binding(
            get: { selection != nil }, set: { if !$0 { selection = nil } }
        ), presenting: selection) { match in
            Button("Confirm \(item.amount.money)") {
                update { try Intelligence.confirm(match, for: item, in: payments) }
            }
        } message: { match in
            Text("\(match.title)\nThis payment will reduce the open balance by \(item.amount.money).")
        }
    }

    @ViewBuilder private var duplicates: some View {
        if item.possibleDuplicate {
            Section {
                ForEach(Intelligence.duplicateTargets(item, in: payments)) { target in
                    Button {
                        do {
                            try Ledger.save(context) { try Intelligence.merge(item, into: target, in: payments) }
                            close()
                        } catch { issue = error.localizedDescription }
                    } label: {
                        VStack(alignment: .leading) {
                            Text("Merge with \(target.name)")
                            Text("\(target.walletLabel) · \(target.date.formatted()) · \(target.source)")
                                .font(.caption).foregroundStyle(.secondary)
                            if !target.reference.isEmpty { Text(target.reference).font(.caption) }
                        }
                    }
                }
                Button("Keep as a separate payment") {
                    update {
                        item.possibleDuplicate = false
                        Intelligence.reconcile(item, in: payments)
                    }
                }
            } header: { Text("Possible duplicate") } footer: {
                Text("Excluded from totals until confirmed. You can undo a merge from the original payment.")
            }
        }
        ForEach(payments.filter { $0.mergedIntoID == item.id }) { copy in
            Section {
                Text("\(copy.name) · \(copy.source) · \(copy.date.formatted())")
                if !copy.reference.isEmpty { LabeledContent("Reference", value: copy.reference) }
                Button("Undo merge") { update { copy.mergedIntoID = nil } }
            } header: { Text("Merged alert") } footer: {
                Text("Undo sends the second alert back to review.")
            }
        }
    }

    @ViewBuilder private var repaymentOptions: some View {
        let choices = Intelligence.repayments(item, groups: groups, items: payments)
        let named = choices.filter(\.nameMatch)
        let others = choices.filter { !$0.nameMatch }
        if !choices.isEmpty {
            Section {
                ForEach(named) { match in repaymentButton(match) }
                if !others.isEmpty {
                    DisclosureGroup(named.isEmpty ? "Check open balances" : "Other open balances") {
                        ForEach(others) { match in repaymentButton(match) }
                    }
                }
            } header: { Text("Possible group repayment") } footer: {
                Text("Choose a group only if this payment settles an outstanding share.")
            }
        }
    }

    private func repaymentButton(_ match: RepaymentMatch) -> some View {
        Button { selection = match } label: {
            VStack(alignment: .leading) {
                Text(match.title)
                Text("\(match.limit.money) open" + (match.nameMatch ? " · Name matches" : ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func unlink() { update { Intelligence.unlink(item, in: payments) } }

    private func update(_ changes: () throws -> Void) {
        do { try Ledger.save(context, changes: changes) }
        catch { issue = error.localizedDescription }
    }
}

private struct PurchaseChooser: View {
    let item: Payment
    let payments: [Payment]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var close
    @State private var query = ""
    @State private var issue: String?

    var body: some View {
        let book = ReturnBook(payments)
        let matches = Intelligence.purchases(for: item, in: payments).filter {
            query.isEmpty || [$0.name, $0.reference, $0.orderID, $0.walletLabel].joined(separator: " ").localizedCaseInsensitiveContains(query)
        }
        NavigationStack {
            List {
                Section {
                    ForEach(matches) { purchase in
                        Button {
                            do {
                                try Ledger.save(context) {
                                    let current = try context.fetch(FetchDescriptor<Payment>())
                                    try Intelligence.link(item, to: purchase, in: current)
                                }
                                close()
                            } catch { issue = error.localizedDescription }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                LabeledContent(purchase.name, value: book.outstanding(purchase).money)
                                Text("\(purchase.date.formatted()) · \(purchase.walletLabel)")
                                if !purchase.reference.isEmpty { Text(purchase.reference) }
                                if purchase.groupID != nil { Text("Shared bill · adjusts all shares") }
                            }.font(.subheadline)
                        }
                    }
                } header: { Text("Apply \(item.amount.money) to a purchase") } footer: {
                    Text(item.kind == .reversal ? "Only full, unreimbursed purchases qualify for reversal." : "Amounts shown are the remaining refundable balances.")
                }
            }
            .navigationTitle("Original purchase").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Merchant, wallet or reference")
            .toolbar { Button("Cancel") { close() } }.issue($issue)
        }
    }
}
