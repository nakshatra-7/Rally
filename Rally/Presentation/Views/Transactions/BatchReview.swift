import SwiftUI
import SwiftData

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
