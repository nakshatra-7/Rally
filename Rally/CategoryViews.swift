import SwiftUI
import SwiftData

extension EnvironmentValues {
    @Entry var categoryCatalog = CategoryCatalog([])
}

extension SpendingCategory {
    static let palette: [(String, Color)] = [
        ("Jade", .jade), ("Blue", .blue), ("Indigo", .indigo), ("Purple", .purple),
        ("Pink", .pink), ("Orange", .orange), ("Teal", .teal), ("Gray", .gray)
    ]
    var tint: Color { Self.palette.first { $0.0 == colorName }?.1 ?? .jade }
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

struct CategoriesView: View {
    @Environment(\.categoryCatalog) private var catalog
    @Query private var rules: [PayeeRule]
    @State private var creating = false
    @State private var editing: SpendingCategory?
    @State private var parent: SpendingCategory?

    var body: some View {
        List {
            Section {
                NavigationLink { RulesView() } label: {
                    Label("Merchant rules", systemImage: "arrow.triangle.branch")
                    Spacer()
                    Text("\(rules.filter { !$0.own }.count)").foregroundStyle(.secondary)
                }
                Button("Add category", systemImage: "plus.circle") { creating = true }
            }
            Section {
                ForEach(catalog.roots.filter { !$0.archived }) { root in
                    categoryRow(root)
                    ForEach(catalog.children(of: root.key).filter { !$0.archived }) { child in
                        categoryRow(child).padding(.leading, 30)
                    }
                }
            } header: { Text("Categories") } footer: {
                Text("Tap a category to edit it. Use + beside a category to add a subcategory.")
            }
            let archived = catalog.all.filter { $0.archived }
            if !archived.isEmpty {
                Section("Archived") {
                    ForEach(archived) { categoryRow($0) }
                }
            }
        }
        .navigationTitle("Categories")
        .sheet(isPresented: $creating) { CategoryEditor() }
        .sheet(item: $editing) { CategoryEditor(existing: $0) }
        .sheet(item: $parent) { CategoryEditor(parent: $0) }
    }

    private func categoryRow(_ value: SpendingCategory) -> some View {
        HStack {
            Button { editing = value } label: {
                HStack(spacing: 12) {
                    Image(systemName: value.icon).foregroundStyle(value.tint)
                        .frame(width: 34, height: 34).background(value.tint.opacity(0.13), in: Circle())
                    Text(value.archived ? catalog.path(value.key) : value.name).foregroundStyle(.primary)
                    Spacer()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if value.parentKey == nil && !value.archived {
                Button { parent = value } label: { Image(systemName: "plus").frame(width: 44, height: 44) }
                    .buttonStyle(.borderless).accessibilityLabel("Add subcategory to \(value.name)")
            }
        }
    }
}

struct CategoryEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.categoryCatalog) private var catalog
    @Environment(\.dismiss) private var close
    @State private var draft: CategoryDraft
    @State private var issue: String?
    @State private var confirming = false
    let existing: SpendingCategory?
    let saved: (SpendingCategory) -> Void

    init(existing: SpendingCategory? = nil, parent: SpendingCategory? = nil,
         saved: @escaping (SpendingCategory) -> Void = { _ in }) {
        self.existing = existing
        self.saved = saved
        _draft = State(initialValue: CategoryDraft(existing, parent: parent))
    }

    var body: some View {
        let warning = draft.validation(existing, in: catalog)
        let tint = SpendingCategory.palette.first { $0.0 == draft.color }?.1 ?? Color.jade
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Image(systemName: draft.icon).foregroundStyle(tint).frame(width: 32, height: 32)
                            .background(tint.opacity(0.12), in: Circle())
                        TextField("Category name", text: $draft.name)
                    }
                    if existing.map({ catalog.children(of: $0.key).isEmpty }) ?? true {
                        Picker("Parent category", selection: $draft.parent) {
                            Text("None").tag(String?.none)
                            ForEach(catalog.roots.filter { $0.key != existing?.key && (!$0.archived || $0.key == draft.parent) }) {
                                Text($0.name).tag(Optional($0.key))
                            }
                        }
                    }
                    if let warning, !draft.name.clean.isEmpty { Text(warning).font(.caption).foregroundStyle(.red) }
                } footer: {
                    if existing != nil { Text("Renaming or moving a category also updates how past spending is grouped.") }
                }
                Section("Color") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))]) {
                        ForEach(SpendingCategory.palette, id: \.0) { name, color in
                            Button { draft.color = name } label: {
                                Circle().fill(color).frame(width: 28, height: 28)
                                    .overlay { if draft.color == name { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) } }
                                    .frame(width: 44, height: 44)
                            }.buttonStyle(.plain).accessibilityLabel(name)
                                .accessibilityAddTraits(draft.color == name ? .isSelected : [])
                        }
                    }
                }
                Section("Icon") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))]) {
                        ForEach(SpendingCategory.icons, id: \.self) { icon in
                            Button { draft.icon = icon } label: {
                                Image(systemName: icon).frame(width: 44, height: 44)
                                    .foregroundStyle(draft.icon == icon ? tint : Color.secondary)
                                    .background(draft.icon == icon ? tint.opacity(0.15) : Color.clear, in: Circle())
                            }.buttonStyle(.plain).accessibilityLabel(icon)
                                .accessibilityAddTraits(draft.icon == icon ? .isSelected : [])
                        }
                    }
                }
                if let existing {
                    Section {
                        Button(existing.archived ? "Restore category" : "Archive category") { confirming = true }
                    } footer: {
                        Text("Archived categories keep their history. Their subcategories and rules pause until you restore the parent.")
                    }
                }
            }
            .navigationTitle(existing == nil ? (draft.parent == nil ? "New category" : "New subcategory") : "Edit category")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { close() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            let value = try draft.save(existing, in: context)
                            saved(value)
                            close()
                        } catch { issue = error.localizedDescription }
                    }.disabled(warning != nil)
                }
            }
            .confirmationDialog(existing?.archived == true ? "Restore category?" : "Archive category?", isPresented: $confirming) {
                Button(existing?.archived == true ? "Restore" : "Archive") {
                    do {
                        try Ledger.save(context) { existing?.archived.toggle() }
                        close()
                    } catch { issue = error.localizedDescription }
                }
            }.issue($issue)
        }
    }
}
