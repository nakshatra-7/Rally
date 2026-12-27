import Foundation
import SwiftData

// Existing payments use the original category names as keys. New keys never depend on display names.
@Model final class SpendingCategory {
    @Attribute(.unique) var key: String
    var name: String
    var parentKey: String?
    var icon: String
    var colorName: String
    var archived = false

    init(_ name: String, key: String = UUID().uuidString, parent: String? = nil,
         icon: String = "tag", color: String = "Jade") {
        self.key = key
        self.name = name
        self.parentKey = parent
        self.icon = icon
        self.colorName = color
    }

    static let icons = ["tag", "basket", "fork.knife", "bag", "tshirt", "cross.case", "car", "house",
                        "bolt", "sofa", "repeat", "film", "sparkles", "ellipsis.circle", "cup.and.saucer",
                        "airplane", "book", "gift", "pawprint", "dumbbell", "bus", "music.note", "heart", "gamecontroller"]

    @MainActor static func prepare(_ store: ModelContainer) throws -> ModelContainer {
        let context = store.mainContext
        let existing = try context.fetch(FetchDescriptor<SpendingCategory>())
        let keys = Set(existing.map(\.key))
        let defaults = ["Groceries": "basket", "Dining": "fork.knife", "Shopping": "bag", "Clothing": "tshirt",
                        "Health": "cross.case", "Transport": "car", "Rent": "house", "Utilities": "bolt",
                        "Household": "sofa", "Subscriptions": "repeat", "Entertainment": "film",
                        "Personal care": "sparkles", "Other": "ellipsis.circle"]
        try Ledger.save(context) {
            for name in Category.list where name != Category.unknown && !keys.contains(name) {
                context.insert(SpendingCategory(name, key: name, icon: defaults[name] ?? "tag"))
            }
        }
        return store
    }
}
