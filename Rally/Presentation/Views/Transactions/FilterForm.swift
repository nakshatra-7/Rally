import SwiftUI
import SwiftData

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
