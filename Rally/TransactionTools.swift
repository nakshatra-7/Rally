import SwiftUI
import SwiftData

struct PaymentEditor: View {
    struct Part: Identifiable {
        var id = UUID()
        var key: String
        var amount: String
    }
    let item: Payment
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var close
    @Query private var payments: [Payment]
    @State private var name: String
    @State private var amount: String
    @State private var method: String
    @State private var date: Date
    @State private var notes: String
    @State private var tags: String
    @State private var expected: String
    @State private var parts: [Part]
    @State private var remember = true
    @State private var issue: String?

    init(item: Payment) {
        self.item = item
        _name = State(initialValue: item.name)
        _amount = State(initialValue: item.amount.entry)
        _method = State(initialValue: item.method)
        _date = State(initialValue: item.date)
        _notes = State(initialValue: item.notes ?? "")
        _tags = State(initialValue: (item.tags ?? []).joined(separator: ", "))
        _expected = State(initialValue: item.expectedRefund?.entry ?? "")
        _parts = State(initialValue: item.parts.isEmpty ? [Part(key: item.category, amount: item.amount.entry)] :
            item.parts.map { Part(key: $0.key, amount: $0.amount.entry) })
    }

    var body: some View {
        let locked = !item.freeToMatch || payments.contains { $0.originalID == item.id || $0.mergedIntoID == item.id }
        NavigationStack {
            Form {
                Section {
                    TextField("Merchant or payee", text: $name)
                    LabeledContent("Amount in ₹") {
                        TextField("0", text: $amount).multilineTextAlignment(.trailing).keyboardType(.decimalPad).disabled(locked)
                    }
                    DatePicker("Date", selection: $date, in: ...Date.now).disabled(locked)
                    if !locked && item.account == nil && item.payeeID.isEmpty && item.method != "Group" {
                        Picker("Method", selection: $method) {
                            ForEach(["UPI","Card","Cash","Bank"], id: \.self) { Text($0) }
                        }
                    }
                } footer: {
                    if locked { Text("Amount and date are linked. Edit the group bill or undo the link first.") }
                }
                if item.kind == .purchase {
                    Section {
                        ForEach($parts) { $part in
                            CategoryPicker(category: $part.key)
                            if parts.count > 1 {
                                HStack {
                                    TextField("Amount in ₹", text: $part.amount).keyboardType(.decimalPad)
                                    Button("Remove", role: .destructive) {
                                        let key = part.id
                                        parts.removeAll { $0.id == key }
                                    }.buttonStyle(.borderless)
                                }
                            }
                        }
                        if !item.payeeID.isEmpty && parts.count == 1 {
                            Toggle("Remember for this UPI ID", isOn: $remember)
                        }
                        Button("Add category", systemImage: "plus.circle") {
                            if parts.count == 1 { parts[0].amount = "" }
                            parts.append(Part(key: Category.unknown, amount: ""))
                        }
                        if parts.count > 1 {
                            let remaining = (Paise.parse(amount) ?? 0) - parts.reduce(0) { $0 + (Paise.parse($1.amount) ?? 0) }
                            LabeledContent(remaining < 0 ? "Over by" : "Remaining", value: abs(remaining).money)
                        }
                    } header: { Text("Category allocation") } footer: {
                        Text("Allocate the full purchase. Shared costs and returns are distributed in those proportions. Mixed categories apply only to this purchase.")
                    }
                    if item.funded > 0 {
                        Section {
                            TextField("Expected total in ₹", text: $expected).keyboardType(.decimalPad)
                        } header: { Text("Expected refund") } footer: {
                            Text("Include any amount already returned. Only actual linked credits reduce spending. Clear to stop tracking.")
                        }
                    }
                }
                Section("Private details") {
                    TextField("Notes", text: $notes, axis: .vertical)
                    TextField("Tags, separated by commas", text: $tags)
                }
            }
            .navigationTitle("Edit payment").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { close() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            }.issue($issue)
        }
    }

    private func save() {
        guard let value = Paise.parse(amount), expected.clean.isEmpty || Paise.parse(expected) != nil else {
            issue = "Check the payment and refund amounts."
            return
        }
        let allocations = parts.map { CategoryPart(key: $0.key, amount: parts.count == 1 ? value : Paise.parse($0.amount) ?? 0) }
        do {
            try Ledger.save(context) {
                let oldCategory = item.category
                try item.revise(name: name, amount: value, date: date, method: method, notes: notes,
                                tags: tags.split(separator: ",").map { String($0).clean }.filter { !$0.isEmpty },
                                categories: allocations, expected: Paise.parse(expected), items: payments)
                if item.kind == .purchase && item.categoryData == nil && oldCategory != item.category && remember {
                    try Ledger.remember(item, in: context)
                }
            }
            close()
        } catch { issue = error.localizedDescription }
    }
}

struct ActivityFilters {
    var wallet: UUID?
    var group: UUID?
    var category = ""
    var method = ""
    var source = ""
    var type = ""
    var minimum = ""
    var maximum = ""
    var useDates = false
    var start = SpendingReport.start(of: .now)
    var end = Date.now
    var active: Bool {
        wallet != nil || group != nil || useDates || ![category,method,source,type,minimum,maximum].allSatisfy(\.isEmpty)
    }
    func includes(_ item: Payment, _ catalog: CategoryCatalog) -> Bool {
        let calendar = Month.calendar
        if useDates && (item.date < calendar.startOfDay(for: start) || item.date >= calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: end))!) { return false }
        if let wallet, item.account?.id != wallet { return false }
        if let group, item.groupID != group { return false }
        if !category.isEmpty && !item.categoryKeys.contains(where: { $0 == category || catalog.root($0) == category }) { return false }
        return (source.isEmpty || item.source.components(separatedBy: " + ").contains(source)) &&
            (type.isEmpty || item.type == type) && (method.isEmpty || item.method == method) &&
            item.amount >= (Paise.parse(minimum) ?? 0) && item.amount <= (Paise.parse(maximum) ?? .max)
    }
}

struct FilterForm: View {
    @Binding var filters: ActivityFilters
    @Environment(\.dismiss) private var close
    @Environment(\.categoryCatalog) private var catalog
    @Query private var accounts: [WalletAccount]
    @Query private var groups: [SplitGroup]
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Date range", isOn: $filters.useDates)
                    if filters.useDates {
                        DatePicker("From", selection: $filters.start, in: ...filters.end, displayedComponents: .date)
                        DatePicker("Through", selection: $filters.end, in: filters.start..., displayedComponents: .date)
                    }
                    TextField("Minimum ₹", text: $filters.minimum).keyboardType(.decimalPad)
                    TextField("Maximum ₹", text: $filters.maximum).keyboardType(.decimalPad)
                }
                Section {
                    Picker("Wallet", selection: $filters.wallet) {
                        Text("Any").tag(UUID?.none)
                        ForEach(accounts) { Text($0.displayName).tag(Optional($0.id)) }
                    }
                    Picker("Group", selection: $filters.group) {
                        Text("Any").tag(UUID?.none)
                        ForEach(groups) { Text($0.name).tag(Optional($0.id)) }
                    }
                    Picker("Category", selection: $filters.category) {
                        Text("Any").tag("")
                        Text(Category.unknown).tag(Category.unknown)
                        ForEach(catalog.all) { Text(catalog.path($0.key)).tag($0.key) }
                    }
                    menu("Type", Kind.allCases.map(\.rawValue), $filters.type)
                    menu("Method", ["Card","UPI","Bank","Cash","Group"], $filters.method)
                    menu("Source", ["SMS","Email","Shortcuts","Manual","Pasted alert"], $filters.source)
                }
                Button("Reset filters") { filters = ActivityFilters() }
            }.navigationTitle("Activity filters").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { close() } }
        }
    }
    private func menu(_ title: String, _ choices: [String], _ selection: Binding<String>) -> some View {
        Picker(title, selection: selection) {
            Text("Any").tag("")
            ForEach(choices, id: \.self) { Text($0) }
        }
    }
}

struct BatchReview: View {
    let items: [Payment]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var close
    @State private var selected = Set<UUID>()
    @State private var category = Category.unknown
    @State private var tag = ""
    @State private var recategorize = true
    @State private var issue: String?
    @State private var confirm = false

    var body: some View {
        let choices = items.filter { !$0.possibleDuplicate && (!recategorize || ($0.kind == .purchase && $0.categoryData == nil)) }
        let targets = choices.filter { selected.contains($0.id) }
        NavigationStack {
            List {
                Section {
                    Toggle("Set category", isOn: $recategorize)
                    if recategorize { CategoryPicker(category: $category) }
                    TextField("Add a tag", text: $tag)
                    Button("Select all shown") { selected = Set(choices.map(\.id)) }
                } footer: { Text("Only selected payments change. Mixed purchases keep their category allocations. Saved rules stay unchanged.") }
                ForEach(choices) { item in
                    Button {
                        if !selected.insert(item.id).inserted { selected.remove(item.id) }
                    } label: {
                        HStack {
                            Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                            VStack(alignment: .leading) {
                                Text(item.name)
                                Text(item.date.formatted()).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(item.amount.money)
                        }
                    }
                }
            }.navigationTitle("Batch edit").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { close() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Apply \(targets.count)") { confirm = true }.disabled(targets.isEmpty || (!recategorize && tag.clean.isEmpty))
                    }
                }.confirmationDialog("Update \(targets.count) selected payments?", isPresented: $confirm) {
                    Button("Update payments") {
                        do {
                            try Ledger.save(context) {
                                for item in targets {
                                    if recategorize {
                                        item.correct("Category", item.category, category)
                                        item.category = category
                                    }
                                    if !tag.clean.isEmpty && !(item.tags ?? []).contains(tag.clean) {
                                        item.correct("Added tag", "", tag.clean)
                                        item.tags = (item.tags ?? []) + [tag.clean]
                                    }
                                }
                            }
                            close()
                        } catch { issue = error.localizedDescription }
                    }
                }.issue($issue)
        }
    }
}
