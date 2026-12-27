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
