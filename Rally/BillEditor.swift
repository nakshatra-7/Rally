import SwiftUI
import SwiftData

struct BillEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var close
    @State private var draft: BillDraft
    @State private var issue: String?
    @Query private var payments: [Payment]

    let template: WalletRecord?
    let period: Date?
    @State private var forwarded = ""
    init(group: SplitGroup, payment: Payment? = nil, template: WalletRecord? = nil, period: Date? = nil) {
        self.template = template
        self.period = period
        var bill = BillDraft(group: group, payment: payment)
        if let template, let plan = template.plan {
            if payment == nil {
                bill.name = template.title
                bill.category = plan.category
                bill.payer = group.isActive(plan.payer) ? plan.payer : 0
                bill.date = min(.now, template.due(period ?? .now))
            }
            bill.amount = template.value?.entry ?? ""
            if var recipe = plan.recipe, recipe.inputs.count <= group.members.count {
                recipe.inputs += Array(repeating: "", count: group.members.count - recipe.inputs.count)
                for i in group.members.indices where !group.isActive(i) { recipe.inputs[i] = "" }
                for i in recipe.lines.indices { recipe.lines[i].participants.removeAll { !group.isActive($0) } }
                bill.recipe = recipe
            }
        }
        _draft = State(initialValue: bill)
    }

    private var locked: Bool {
        guard let payment = draft.payment else { return false }
        return ReturnBook(payments).returned(payment) > 0
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if draft.manual {
                        TextField("Bill name", text: $draft.name)
                        CategoryPicker(category: $draft.category)
                        DatePicker("Date", selection: $draft.date, in: ...Date.now)
                    } else if let payment = draft.payment {
                        LabeledContent(payment.name, value: payment.amount.money)
                        if let value = draft.total, value <= payment.amount {
                            LabeledContent("Private portion", value: (payment.amount - value).money)
                        }
                    }
                    HStack {
                        Text("Shared amount")
                        TextField("₹0", text: $draft.amount).multilineTextAlignment(.trailing)
                            .keyboardType(.decimalPad).font(.title3.monospacedDigit())
                            .disabled(draft.manual && locked)
                    }
                } footer: {
                    if !draft.manual { Text("Only the shared portion appears in the group. The rest stays personal.") }
                    if locked { Text("Enter shares before refunds. Linked returns adjust the resulting balances automatically.") }
                }
                if draft.manual { funding }
                if draft.payment == nil && draft.payer > 0 {
                    DisclosureGroup("Use a forwarded bank alert") {
                        TextField("Paste one alert", text: $forwarded, axis: .vertical)
                        Button("Fill bill details") {
                            do {
                                let alert = try BankAlert.parse(forwarded)
                                guard alert.kind == .purchase else { throw LedgerError.unsupported }
                                draft.name = alert.name
                                draft.amount = alert.amount.entry
                                draft.category = alert.category
                                draft.date = min(alert.date, .now)
                                forwarded = ""
                            } catch { issue = error.localizedDescription }
                        }
                    }
                }
                allocation
                if let warning = draft.warning {
                    Label(warning, systemImage: "info.circle").font(.subheadline).foregroundStyle(.secondary)
                } else if let shares = draft.shares, let paid = draft.paid {
                    Section("Bill preview · before returns") {
                        ForEach(shares.indices, id: \.self) { i in
                            if shares[i] > 0 || paid[i] > 0 {
                                let net = paid[i] - shares[i]
                                VStack(alignment: .leading, spacing: 4) {
                                    LabeledContent(draft.group.members[i], value: balanceLabel(net))
                                    Text("Paid \(paid[i].money) · Share \(shares[i].money)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(draft.group.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { close() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do { try draft.save(in: context, plan: template, period: period); WalletNotifications.refresh(context); close() }
                        catch { issue = error.localizedDescription }
                    }.disabled(draft.warning != nil || draft.group.archived)
                }
            }.issue($issue)
        }
    }

    private var funding: some View {
        Section {
            Picker("Paid by", selection: $draft.payer) {
                ForEach(draft.eligible, id: \.self) { i in Text(draft.group.members[i]).tag(i) }
                Text("Multiple people").tag(-1)
            }.disabled(locked)
            if draft.payer == -1 {
                ForEach(draft.eligible, id: \.self) { i in
                    HStack {
                        Text(draft.group.members[i])
                        TextField("₹0", text: $draft.contributions[i]).keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing).disabled(locked)
                    }
                }
            }
            if draft.payer == 0 || (draft.payer == -1 && (Paise.parse(draft.contributions[0]) ?? 0) > 0) {
                AccountPicker(method: "Group", selection: $draft.account)
            }
        } footer: {
            if draft.payer == -1 { Text("Contributions must add up to the shared amount. Only your contribution counts towards your wallet.") }
        }
    }

    @ViewBuilder private var allocation: some View {
        Section {
            Picker("Split", selection: Binding(get: { draft.recipe.mode }, set: { draft.choose($0) })) {
                ForEach(AllocationMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if draft.recipe.mode != .items {
                let shares = draft.shares
                ForEach(draft.eligible, id: \.self) { i in
                    HStack {
                        if draft.recipe.mode == .equal {
                            Toggle(draft.group.members[i], isOn: Binding(
                                get: { draft.recipe.inputs[i] == "1" },
                                set: { draft.recipe.inputs[i] = $0 ? "1" : "0" }
                            ))
                        } else {
                            Text(draft.group.members[i])
                            TextField(placeholder, text: $draft.recipe.inputs[i])
                                .keyboardType(draft.recipe.mode == .weights ? .numberPad : .decimalPad)
                                .multilineTextAlignment(.trailing)
                            if draft.recipe.mode == .percent { Text("%").foregroundStyle(.secondary) }
                        }
                        if let shares, draft.recipe.mode != .exact {
                            Text(shares[i].money).font(.caption.monospacedDigit())
                                .frame(minWidth: 60, alignment: .trailing).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        } header: { Text("Who shares this bill?") } footer: {
            switch draft.recipe.mode {
            case .weights: Text("A weight of 2 gets twice the share of 1. Leave blank to exclude someone.")
            case .percent: Text("Enter percentages to two decimal places, totalling 100%.")
            case .items: Text("Each item is divided equally among its selected participants.")
            default: EmptyView()
            }
        }
        if draft.recipe.mode == .items {
            ForEach($draft.recipe.lines) { $line in
                Section {
                    TextField("Item name", text: $line.name)
                    TextField("Amount in ₹", text: $line.amount).keyboardType(.decimalPad)
                    ForEach(draft.eligible, id: \.self) { i in
                        Toggle(draft.group.members[i], isOn: Binding(
                            get: { line.participants.contains(i) },
                            set: { enabled in
                                line.participants.removeAll { $0 == i }
                                if enabled { line.participants.append(i) }
                            }
                        ))
                    }
                    Button("Remove item", role: .destructive) {
                        let id = line.id
                        draft.recipe.lines.removeAll { $0.id == id }
                    }
                }
            }
            Section {
                let sum = draft.recipe.lines.reduce(Paise(0)) { $0 + (Paise.parse($1.amount) ?? 0) }
                LabeledContent("Items total", value: sum.money)
                Button("Add item", systemImage: "plus.circle") {
                    let line = BillLine(participants: draft.eligible)
                    draft.recipe.lines.append(line)
                }
            }
        }
    }

    private var placeholder: String {
        switch draft.recipe.mode {
        case .weights: "Weight"
        case .percent: "0"
        default: "₹0"
        }
    }
}
