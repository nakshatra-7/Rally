import SwiftUI
import SwiftData

struct RulesView: View {
    @Environment(\.categoryCatalog) private var catalog
    @Query(sort: \PayeeRule.address) private var rules: [PayeeRule]
    @State private var search = ""
    @State private var creating = false
    @State private var editing: PayeeRule?

    var body: some View {
        let filtered = rules.filter {
            !$0.own && (search.isEmpty || $0.matchText.localizedCaseInsensitiveContains(search) ||
                catalog.path($0.category).localizedCaseInsensitiveContains(search))
        }
        List {
            Section {
                Button("Add rule", systemImage: "plus.circle") { creating = true }
            } footer: {
                Text("An exact UPI ID takes priority. Merchant names match purchases without a UPI ID. Personal IDs are managed in Wallets.")
            }
            if filtered.isEmpty {
                ContentUnavailableView(search.isEmpty ? "No saved rules" : "No matches", systemImage: "tag",
                    description: Text(search.isEmpty ? "Assign a category to a UPI payment or add a merchant rule here." : "Try another merchant or category."))
            }
            ForEach(RuleKind.allCases, id: \.self) { kind in
                let matches = filtered.filter { $0.matchKind == kind }
                if !matches.isEmpty {
                    Section(kind == .upi ? "UPI IDs" : "Merchants") {
                        ForEach(matches) { rule in
                            Button { editing = rule } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: catalog[rule.category]?.icon ?? "tag")
                                        .foregroundStyle(catalog[rule.category]?.tint ?? Color.jade)
                                        .frame(width: 30)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(rule.matchText).foregroundStyle(.primary)
                                        Text(catalog.path(rule.category)).foregroundStyle(.secondary).font(.subheadline)
                                    }
                                    Spacer()
                                    if !catalog.active(rule.category) { Text("Paused").font(.caption).foregroundStyle(.secondary) }
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }.navigationTitle("Merchant rules")
            .searchable(text: $search, prompt: "Merchant, UPI ID or category")
            .sheet(isPresented: $creating) { RuleEditor() }
            .sheet(item: $editing) { RuleEditor(rule: $0) }
    }
}

struct RuleEditor: View {
    @Environment(\.categoryCatalog) private var catalog
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var close
    @Query private var rules: [PayeeRule]
    @Query(sort: \Payment.date, order: .reverse) private var payments: [Payment]
    let rule: PayeeRule?
    @State private var draft: RuleDraft
    @State private var selected = Set<UUID>()
    @State private var confirmingRemoval = false
    @State private var issue: String?

    init(rule: PayeeRule? = nil, payment: Payment? = nil) {
        self.rule = rule
        _draft = State(initialValue: RuleDraft(rule, payment: payment))
    }

    var body: some View {
        let warning = draft.validation(rule, rules: rules, catalog: catalog)
        let matches = payments.filter { $0.matchesRule(draft.key) && $0.category != draft.category }
        NavigationStack {
            Form {
                Section {
                    Picker("Match", selection: $draft.kind) {
                        ForEach(RuleKind.allCases, id: \.self) { Text($0.rawValue) }
                    }.pickerStyle(.segmented)
                    TextField(draft.kind == .upi ? "name@bank" : "Exact merchant name", text: $draft.text)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    CategoryPicker(category: $draft.category)
                    if let warning, !draft.text.clean.isEmpty {
                        Text(warning).font(.caption).foregroundStyle(.secondary)
                    }
                } footer: {
                    Text(draft.kind == .upi ? "Matches this full destination UPI ID, even if the display name changes." :
                         "Matches the full name regardless of case or extra spaces. Applies to purchases without a UPI ID.")
                }
                if warning == nil {
                    Section {
                        if !matches.isEmpty {
                            Button(selected.count == matches.count ? "Clear selection" : "Select all \(matches.count)") {
                                selected = selected.count == matches.count ? [] : Set(matches.map(\.id))
                            }
                            ForEach(matches) { item in
                                Button {
                                    if !selected.insert(item.id).inserted { selected.remove(item.id) }
                                } label: {
                                    HStack {
                                        Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(Color.jade)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(item.name)
                                            Text(item.date.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary)
                                            Text(catalog.path(item.category) + " → " + catalog.path(draft.category))
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Text(item.amount.money).font(.callout.monospacedDigit())
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                    .accessibilityAddTraits(selected.contains(item.id) ? .isSelected : [])
                            }
                        } else {
                            Text("No past payments to update").foregroundStyle(.secondary)
                        }
                    } header: { Text("Past purchases · \(selected.count) selected") } footer: {
                        Text("The rule applies to future purchases. Only selected past payments will change.")
                    }
                }
                if rule != nil {
                    Button("Delete rule", role: .destructive) { confirmingRemoval = true }
                }
            }
            .navigationTitle(rule == nil ? "New rule" : "Edit rule")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: draft.key) { _, _ in selected.removeAll() }
            .onChange(of: draft.category) { _, _ in selected.removeAll() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { close() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            try draft.save(rule, applying: selected, in: context)
                            close()
                        } catch { issue = error.localizedDescription }
                    }.disabled(warning != nil)
                }
            }
            .confirmationDialog("Delete this rule? Past payments keep their categories.", isPresented: $confirmingRemoval, titleVisibility: .visible) {
                Button("Delete rule", role: .destructive) {
                    guard let rule, !rule.own else { return }
                    do {
                        try Ledger.save(context) { context.delete(rule) }
                        close()
                    } catch { issue = error.localizedDescription }
                }
            }.issue($issue)
        }
    }
}
