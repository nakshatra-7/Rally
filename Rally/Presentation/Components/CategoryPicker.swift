import SwiftUI
import SwiftData

extension EnvironmentValues {
    @Entry var categoryCatalog = CategoryCatalog([])
}

struct CategoryPicker: View {
    @Binding var category: String
    @Environment(\.categoryCatalog) private var catalog
    @State private var creating = false

    var body: some View {
        Menu {
            Button { category = Category.unknown } label: { Label("Uncategorized", systemImage: "questionmark") }
            ForEach(catalog.roots.filter { !$0.archived }) { root in
                let children = catalog.children(of: root.key).filter { !$0.archived }
                if children.isEmpty {
                    option(root)
                } else {
                    Menu {
                        option(root)
                        Divider()
                        ForEach(children) { option($0) }
                    } label: { Label(root.name, systemImage: root.icon) }
                }
            }
            Divider()
            Button("New category", systemImage: "plus") { creating = true }
        } label: {
            LabeledContent("Category") {
                HStack(spacing: 6) {
                    Text(catalog.path(category)).multilineTextAlignment(.trailing)
                    Image(systemName: "chevron.up.chevron.down").font(.caption)
                }
            }
        }
        .sheet(isPresented: $creating) { CategoryEditor { category = $0.key } }
    }

    private func option(_ value: SpendingCategory) -> some View {
        Button { category = value.key } label: {
            Label(value.name, systemImage: category == value.key ? "checkmark" : value.icon)
        }
    }
}
