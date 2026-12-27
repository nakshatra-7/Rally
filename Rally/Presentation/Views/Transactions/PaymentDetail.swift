import SwiftUI
import SwiftData

struct PaymentDetail: View {
    @Query private var rules: [PayeeRule]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var close
    @Query private var groups: [SplitGroup]
    @Query private var payments: [Payment]
    @Bindable var item: Payment
    @State private var issue: String?
    @State private var remember = true
    @State private var deleting = false
    @State private var selectedGroup: SplitGroup?
    @State private var editingRule = false
    @State private var revising = false
    @Environment(\.categoryCatalog) private var catalog

    private var returns: ReturnBook { ReturnBook(payments) }
    private var linked: Paise { returns.returned(item) }
    private var merged: [Payment] { payments.filter { $0.mergedIntoID == item.id } }

    var body: some View {
        Form {
            Section {
                Text(item.amount.money).font(.largeTitle.bold())
                Text(item.name).font(.headline).textSelection(.enabled)
                LabeledContent(item.recordedAt == item.date ? "Imported" : "Date", value: item.date.formatted())
            }
            if !item.possibleDuplicate {
                Section {
                    Button("Edit payment", systemImage: "pencil") { revising = true }
                    if let notes = item.notes, !notes.isEmpty { Text(notes) }
                    if let tags = item.tags, !tags.isEmpty { Text(tags.joined(separator: " · ")).foregroundStyle(.secondary) }
                    if let expected = item.expectedRefund {
                        LabeledContent("Refund outstanding", value: max(0, expected - linked).money)
                    }
                    if let other = item.cardCounterpart { LabeledContent("Also reported by", value: other) }
                    if let history = item.corrections, !history.isEmpty {
                        DisclosureGroup("Correction history") {
                            ForEach(history.indices.reversed(), id: \.self) { i in Text(history[i]).font(.caption) }
                        }
                    }
                }
            }
            MatchSections(item: item, payments: payments, groups: groups)
            if !item.possibleDuplicate {
                classification
                if item.freeToMatch && linked < item.amount && item.kind == .purchase {
                    Section {
                        if groups.allSatisfy(\.archived) { Text("Create a group in Groups to split this payment.").foregroundStyle(.secondary) }
                        else {
                            Menu("Split with a group", systemImage: "person.2") {
                                ForEach(groups.filter { !$0.archived }) { group in Button(group.name) { selectedGroup = group } }
                            }
                        }
                    }
                }
                if let group = groups.first(where: { $0.id == item.groupID }) {
                    groupSection(group)
                }
                if linked > 0 {
                    Section("Returns") {
                        LabeledContent("Returned", value: linked.money)
                        LabeledContent("Net purchase", value: returns.outstanding(item).money)
                        ForEach(payments.filter { $0.originalID == item.id }) { PaymentLink(item: $0) }
                    }
                }
            }
            Section("Payment details") {
                if !item.method.isEmpty { LabeledContent("Method", value: item.method) }
                if item.canAssignWallet {
                    AccountPicker(method: item.method, selection: Binding(
                        get: { item.account },
                        set: { account in update {
                            item.correct("Wallet", item.account?.displayName ?? "", account?.displayName ?? "")
                            item.account = account
                            Intelligence.reconcile(item, in: payments)
                        } }
                    ))
                }
                if !item.canAssignWallet, let account = item.account { LabeledContent("Wallet", value: account.displayName) }
                if !item.wallet.isEmpty && item.wallet != item.account?.displayName {
                    LabeledContent("Original source", value: item.wallet)
                }
                if !item.payeeID.isEmpty { LabeledContent("UPI ID", value: item.payeeID) }
                if !item.reference.isEmpty { LabeledContent("Reference", value: item.reference) }
                if !item.originalReference.isEmpty { LabeledContent("Original reference", value: item.originalReference) }
                if !item.orderID.isEmpty { LabeledContent("Order ID", value: item.orderID) }
                LabeledContent("Added via", value: item.source)
            }
            if linked == 0 && item.peerID == nil && merged.isEmpty && item.mergedIntoID == nil &&
                !(item.kind == .settlement && item.previousType != nil) {
                Button(deleteLabel, role: .destructive) { deleting = true }
            }
        }.navigationTitle("Payment").navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Delete this entry and update totals?", isPresented: $deleting) {
                Button(deleteLabel, role: .destructive) {
                    do { try Ledger.save(context) { context.delete(item) }; close() }
                    catch { issue = error.localizedDescription }
                }
            }.issue($issue)
            .sheet(item: $selectedGroup) { group in BillEditor(group: group, payment: item) }
            .sheet(isPresented: $revising) { PaymentEditor(item: item) }
            .sheet(isPresented: $editingRule) {
                RuleEditor(rule: rules.first { !$0.own && $0.address == item.ruleKey }, payment: item)
            }
    }

    private var deleteLabel: String {
        item.kind == .settlement && item.previousType == nil ? "Undo repayment" : "Delete entry"
    }

    private func groupSection(_ group: SplitGroup) -> some View {
        Section(group.name) {
            if let to = item.receiver {
                LabeledContent("Paid by", value: group.members[item.payer])
                LabeledContent("Received by", value: group.members[to])
                if let note = item.groupNote { LabeledContent("Private note", value: note) }
            } else {
                let shares = returns.shares(item)
                let paid = returns.funding(item, shares: shares)
                ForEach(paid.indices, id: \.self) { i in
                    if paid[i] > 0 { LabeledContent(group.members[i] + " · paid", value: paid[i].money) }
                }
                LabeledContent("Your cost", value: returns.cost(item).money)
                ForEach(shares.indices, id: \.self) { i in
                    if shares[i] > 0 { LabeledContent(group.members[i] + " · group share", value: shares[i].money) }
                }
                if let data = item.splitRecipe, let recipe = try? JSONDecoder().decode(BillRecipe.self, from: data) {
                    LabeledContent("Split", value: recipe.mode.rawValue)
                    if recipe.mode == .items {
                        DisclosureGroup("Original items") {
                            ForEach(recipe.lines) { line in
                                LabeledContent(line.name, value: (Paise.parse(line.amount) ?? 0).money)
                                Text(line.participants.map { group.members[$0] }.joined(separator: ", "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if !group.archived {
                    Button(item.method == "Group" ? "Edit bill" : "Edit split") { selectedGroup = group }
                }
                if item.payer == 0 && item.contributions == nil {
                    Button("Remove split") {
                        update {
                            item.groupID = nil
                            item.shares = []
                            item.splitRecipe = nil
                        }
                    }
                }
            }
        }
    }

    private var classification: some View {
        Section {
            if item.freeToMatch && linked == 0 {
                Picker("Type", selection: Binding(get: { item.kind }, set: { kind in
                    update {
                        item.correct("Type", item.type, kind.rawValue)
                        if kind != .purchase {
                            item.expectedRefund = nil
                            item.expectedSince = nil
                        }
                        item.kind = kind
                        item.skipMatching = true
                        item.reviewedCredit = false
                        if kind == .transfer || kind == .purchase { try Ledger.remember(item, in: context) }
                    }
                })) {
                    ForEach(Kind.allCases.filter { $0 != .settlement }, id: \.self) { Text($0.rawValue) }
                }
            }
            if !item.freeToMatch || linked > 0 { LabeledContent("Type", value: item.type) }
            if item.kind == .purchase && item.categoryData != nil {
                ForEach(item.parts) { part in LabeledContent(catalog.path(part.key), value: part.amount.money) }
            } else if item.kind == .purchase {
                if !item.payeeID.isEmpty { Toggle("Remember for this UPI ID", isOn: $remember) }
                CategoryPicker(category: Binding(get: { item.category }, set: { category in
                    update {
                        item.correct("Category", catalog.path(item.category), catalog.path(category))
                        item.category = category
                        if remember { try Ledger.remember(item, in: context) }
                    }
                }))
                if !item.possibleDuplicate {
                    Button(rules.contains { !$0.own && $0.address == item.ruleKey } ? "Edit merchant rule" : "Create merchant rule",
                           systemImage: "arrow.triangle.branch") { editingRule = true }
                }
            }
        } footer: {
            if !item.payeeID.isEmpty {
                Text("Self-transfer marks this UPI ID as yours. A saved category applies to future purchases at this exact ID.")
            }
        }
    }

    private func update(_ changes: () throws -> Void) {
        do { try Ledger.save(context, changes: changes) }
        catch { issue = error.localizedDescription }
    }
}
