import SwiftUI
import SwiftData

struct PlanList: View {
    var group: SplitGroup? = nil
    @Query(sort: \WalletRecord.title) private var records: [WalletRecord]
    @Query(sort: \Payment.date, order: .reverse) private var payments: [Payment]
    @Query private var groups: [SplitGroup]
    @State private var date = Date.now
    @State private var adding = false

    init(group: SplitGroup? = nil, date: Date = .now) {
        self.group = group
        _date = State(initialValue: date)
    }

    var body: some View {
        let plans = records.filter { $0.plan != nil && (group == nil || group?.id == $0.owner) }
        List {
            MonthNavigation(date: $date, payments: payments)
            Button(group == nil ? "New recurring payment" : "New split template", systemImage: "plus.circle") { adding = true }
            if plans.isEmpty {
                ContentUnavailableView("Nothing scheduled", systemImage: "repeat",
                    description: Text("Track monthly bills or save a group split. A template never creates spending on its own."))
            }
            ForEach(plans) { record in
                let associated = groups.first { $0.id == record.owner }
                let occurrence = record.occurrence(date, items: payments, records: records)
                NavigationLink {
                    PlanDetail(record: record, group: associated, month: date)
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        LabeledContent(record.title, value: record.value?.money ?? "")
                        Text([associated?.name, state(record, occurrence)].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }.navigationTitle(group == nil ? "Recurring payments" : "Split templates")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $adding) { PlanEditor(group: group, period: date) }
    }

    private func state(_ record: WalletRecord, _ occurrence: WalletRecord?) -> String {
        if record.resolved { return "Paused" }
        if record.plan?.recurring != true { return "Reusable split" }
        if let occurrence { return occurrence.title }
        if SpendingReport.start(of: record.date) > SpendingReport.start(of: date) { return "Starts later" }
        return "Due " + SpendingReport.label(record.due(date), format: "d MMM")
    }
}

private struct PlanDetail: View {
    let record: WalletRecord
    let group: SplitGroup?
    let month: Date
    @Environment(\.modelContext) private var context
    @Query(sort: \Payment.date, order: .reverse) private var items: [Payment]
    @Query private var records: [WalletRecord]
    @State private var editing = false
    @State private var adding = false
    @State private var purchase: Payment?
    @State private var issue: String?
    @State private var selected: Payment?
    @State private var search = ""

    var body: some View {
        let occurrence = record.occurrence(month, items: items, records: records)
        let matches = record.matches(month, items: items, records: records)
        let recurring = record.plan?.recurring == true
        List {
            Section {
                LabeledContent(record.title, value: record.value?.money ?? "")
                if recurring { LabeledContent("Due", value: SpendingReport.label(record.due(month), format: "d MMM yyyy")) }
                if let group, let plan = record.plan {
                    LabeledContent("Payer", value: group.members[plan.payer])
                    LabeledContent("Split", value: plan.recipe?.mode.rawValue ?? "Equal")
                }
                Button("Edit template") { editing = true }
                Button(record.resolved ? "Resume" : "Pause") { update { record.resolved.toggle() } }
            }
            if let occurrence {
                Section(occurrence.title) {
                    if let item = items.first(where: { $0.id == occurrence.paymentID }) { PaymentLink(item: item) }
                    Button("Undo \(occurrence.title.lowercased())") { update { context.delete(occurrence) } }
                }
            } else if !record.resolved && group?.archived != true {
                Section {
                    Button(group == nil ? "Record payment" : "Use split for a bill") { adding = true }
                    if recurring {
                        Button("Skip this month") { update { try record.resolve(month, with: nil, context: context) } }
                    }
                } footer: { Text("Check for an existing payment before recording a new one.") }
                if recurring && !matches.isEmpty {
                    Section("Suggested payments") {
                        ForEach(matches) { item in matchButton(item) }
                    }
                }
                Section {
                    TextField("Search this month’s purchases", text: $search)
                    ForEach(eligible.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }) { item in
                        if item.groupID == nil && group != nil {
                            Button("Split \(item.name) · \(item.amount.money)") { purchase = item }
                        } else if recurring && !matches.contains(where: { $0.id == item.id }) { matchButton(item) }
                    }
                } header: { Text("Use an existing payment") }
            }
        }
        .navigationTitle(SpendingReport.label(month)).navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $editing) { PlanEditor(group: group, record: record, period: month) }
        .sheet(isPresented: $adding) {
            if let group { BillEditor(group: group, template: record, period: month) }
            else { EntryView(plan: record, period: month) }
        }
        .sheet(item: $purchase) { item in
            if let group { BillEditor(group: group, payment: item, template: record, period: month) }
        }
        .confirmationDialog("Match this purchase? No new spending will be added.", isPresented: Binding(
            get: { selected != nil }, set: { if !$0 { selected = nil } }), presenting: selected) { item in
                Button("Match \(item.name) · \(item.amount.money)") {
                    update { try record.resolve(month, with: item, context: context) }
                }
            }.issue($issue)
    }

    private var eligible: [Payment] {
        items.filter {
            $0.kind == .purchase && !$0.possibleDuplicate && Month.calendar.isDate($0.date, equalTo: month, toGranularity: .month)
            && ($0.groupID == group?.id || ($0.freeToMatch && record.plan?.payer == 0))
        }
    }
    private func matchButton(_ item: Payment) -> some View {
        Button { selected = item } label: {
            VStack(alignment: .leading) {
                LabeledContent(item.name, value: item.amount.money)
                Text(item.date.formatted()).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private func update(_ changes: () throws -> Void) {
        do { try Ledger.save(context, changes: changes); WalletNotifications.refresh(context) }
        catch { issue = error.localizedDescription }
    }
}

private struct PlanEditor: View {
    let group: SplitGroup?
    let record: WalletRecord?
    let period: Date
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var close
    @Query(sort: \Payment.date, order: .reverse) private var payments: [Payment]
    @State private var title: String
    @State private var amount: String
    @State private var details: MonthlyPlan
    @State private var issue: String?

    init(group: SplitGroup?, record: WalletRecord? = nil, period: Date) {
        self.group = group
        self.record = record
        self.period = period
        _title = State(initialValue: record?.title ?? "")
        _amount = State(initialValue: record?.value?.entry ?? "")
        var plan = record?.plan ?? MonthlyPlan(day: 1, category: Category.unknown, payer: 0, recurring: true, reminder: true)
        if let group {
            var inputs = plan.recipe?.inputs ?? []
            inputs += Array(repeating: "1", count: max(0, group.members.count - inputs.count))
            for i in group.members.indices where !group.isActive(i) { inputs[i] = "0" }
            if plan.recipe == nil { plan.recipe = BillRecipe(inputs: inputs) }
            else { plan.recipe?.inputs = inputs }
        }
        _details = State(initialValue: plan)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name or merchant", text: $title)
                    TextField("Usual amount in ₹", text: $amount).keyboardType(.decimalPad)
                    CategoryPicker(category: $details.category)
                }
                if let group {
                    Section {
                        Picker("Paid by", selection: $details.payer) {
                            ForEach(group.members.indices.filter(group.isActive), id: \.self) { i in Text(group.members[i]).tag(i) }
                        }
                        Menu("Copy split from a bill") {
                            ForEach(payments.filter { $0.groupID == group.id && $0.kind == .purchase }) { item in
                                Button("\(item.name) · \(item.shared.money)") {
                                    let draft = BillDraft(group: group, payment: item)
                                    title = item.name
                                    amount = item.shared.entry
                                    details.category = item.category
                                    details.recipe = draft.recipe
                                    details.payer = item.payer
                                }
                            }
                        }
                        if details.recipe?.mode == .equal {
                            ForEach(group.members.indices.filter(group.isActive), id: \.self) { i in
                                Toggle(group.members[i], isOn: Binding(get: { details.recipe?.inputs[i] == "1" },
                                    set: { details.recipe?.inputs[i] = $0 ? "1" : "0" }))
                            }
                        } else {
                            LabeledContent("Copied split", value: details.recipe?.mode.rawValue ?? "")
                            Button("Use equal shares") { details.recipe = BillRecipe(inputs: group.members.indices.map { group.isActive($0) ? "1" : "0" }) }
                        }
                        Toggle("Expect every month", isOn: $details.recurring)
                    } header: { Text(group.name) }
                }
                if details.recurring {
                    Section {
                        Stepper("Day \(details.day)", value: $details.day, in: 1...31)
                        Toggle("Remind me", isOn: $details.reminder)
                    } footer: { Text("Short months use their last day. Enable recurring reminders in Settings. Confirm each payment before it counts.") }
                }
            }.navigationTitle("Payment template").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { close() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { save() }.disabled(title.clean.isEmpty || Paise.parse(amount) == nil)
                    }
                }.issue($issue)
        }
    }

    private func save() {
        guard let value = Paise.parse(amount) else { return }
        if let recipe = details.recipe, recipe.split(value) == nil {
            issue = "Check the template amount and participants."
            return
        }
        do {
            let target = record ?? WalletRecord("plan", title.clean, date: SpendingReport.start(of: period), owner: group?.id)
            try Ledger.save(context) {
                target.title = title.clean
                target.value = value
                target.data = try JSONEncoder().encode(details)
                if record == nil { context.insert(target) }
            }
            WalletNotifications.refresh(context)
            close()
        } catch { issue = error.localizedDescription }
    }
}
