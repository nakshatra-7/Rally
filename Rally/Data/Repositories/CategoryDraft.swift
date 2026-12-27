import Foundation
import SwiftData

struct CategoryDraft {
    var name: String
    var parent: String?
    var icon: String
    var color: String

    init(_ existing: SpendingCategory? = nil, parent: SpendingCategory? = nil) {
        name = existing?.name ?? ""
        self.parent = existing?.parentKey ?? parent?.key
        icon = existing?.icon ?? parent?.icon ?? "tag"
        color = existing?.colorName ?? parent?.colorName ?? "Jade"
    }

    func validation(_ existing: SpendingCategory?, in catalog: CategoryCatalog) -> String? {
        let normalized = name.normalizedMerchant
        guard !normalized.isEmpty, name.clean.count <= 48 else { return "Use a name between 1 and 48 characters." }
        if normalized == Category.unknown.normalizedMerchant { return "Uncategorized is reserved for payments awaiting review." }
        if let parent {
            guard let root = catalog[parent], root.parentKey == nil, root.key != existing?.key,
                  !root.archived || existing?.parentKey == parent else { return "Choose an active parent category." }
            if let existing, !catalog.children(of: existing.key).isEmpty {
                return "Move the subcategories before changing this parent."
            }
        }
        if catalog.all.contains(where: { $0.key != existing?.key && $0.parentKey == parent && $0.name.normalizedMerchant == normalized }) {
            return "This name already exists here. Check archived categories too."
        }
        return nil
    }

    @MainActor @discardableResult
    func save(_ existing: SpendingCategory? = nil, in context: ModelContext) throws -> SpendingCategory {
        let catalog = CategoryCatalog(try context.fetch(FetchDescriptor<SpendingCategory>()))
        if let message = validation(existing, in: catalog) { throw ClassificationError(message: message) }
        let value = existing ?? SpendingCategory(name.clean)
        try Ledger.save(context) {
            value.name = name.clean
            value.parentKey = parent
            value.icon = icon
            value.colorName = color
            if existing == nil { context.insert(value) }
        }
        return value
    }
}

struct ClassificationError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
