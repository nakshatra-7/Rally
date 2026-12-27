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

struct CategoryCatalog {
    let all: [SpendingCategory]
    private let keyed: [String: SpendingCategory]

    init(_ values: [SpendingCategory]) {
        all = values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        keyed = Dictionary(uniqueKeysWithValues: values.map { ($0.key, $0) })
    }

    subscript(_ key: String) -> SpendingCategory? { keyed[key] }
    var roots: [SpendingCategory] { all.filter { $0.parentKey == nil } }
    func children(of key: String) -> [SpendingCategory] { all.filter { $0.parentKey == key } }
    func root(_ key: String) -> String { self[key]?.parentKey ?? key }
    func title(_ key: String) -> String { self[key]?.name ?? key }
    func path(_ key: String) -> String {
        guard let parent = self[key]?.parentKey else { return title(key) }
        return title(parent) + " › " + title(key)
    }
    func active(_ key: String) -> Bool {
        guard let value = self[key], !value.archived else { return false }
        return value.parentKey.map { self[$0]?.archived == false } ?? true
    }

    func totals(_ report: Month) -> [String: Paise] {
        report.categories.reduce(into: [:]) { $0[root($1.key), default: 0] += $1.value }
    }
}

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

extension String {
    var normalizedMerchant: String {
        lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

enum RuleKind: String, CaseIterable {
    case merchant = "Merchant"
    case upi = "UPI ID"
    func key(_ text: String) -> String {
        self == .upi ? text.clean.lowercased() : "merchant:" + text.normalizedMerchant
    }
}

extension PayeeRule {
    var matchKind: RuleKind { address.hasPrefix("merchant:") ? .merchant : .upi }
    var matchText: String { matchKind == .merchant ? String(address.dropFirst("merchant:".count)) : address }
}

extension Payment {
    var ruleKey: String {
        payeeID.isEmpty ? RuleKind.merchant.key(name) : RuleKind.upi.key(payeeID)
    }

    func matchesRule(_ key: String) -> Bool {
        kind == .purchase && categoryData == nil && !possibleDuplicate && ruleKey == key
    }
}

struct RuleDraft {
    var kind: RuleKind
    var text: String
    var category: String
    var key: String { kind.key(text) }

    init(_ rule: PayeeRule? = nil, payment: Payment? = nil) {
        kind = rule?.matchKind ?? (payment?.payeeID.isEmpty == false ? .upi : .merchant)
        text = rule?.matchText ?? (kind == .upi ? payment?.payeeID : payment?.name) ?? ""
        category = rule?.category ?? payment?.category ?? Category.unknown
    }

    func validation(_ existing: PayeeRule?, rules: [PayeeRule], catalog: CategoryCatalog) -> String? {
        if text.clean.isEmpty { return "Enter a \(kind.rawValue.lowercased())." }
        if kind == .upi && !key.matches(#"^[a-z0-9._-]+@[a-z0-9_-]+$"#) { return "Enter a full UPI ID, including @." }
        if kind == .merchant && text.contains("@") { return "Use the UPI ID option for a payment address." }
        if let conflict = rules.first(where: { $0.address == key && $0 !== existing }) {
            return conflict.own ? "This UPI ID belongs to you. Manage it in Wallets." : "A rule already exists. Edit it in Merchant rules."
        }
        if !catalog.active(category) { return "Choose an active category." }
        return nil
    }

    @MainActor func save(_ existing: PayeeRule? = nil, applying selected: Set<UUID> = [], in context: ModelContext) throws {
        let rules = try context.fetch(FetchDescriptor<PayeeRule>())
        let catalog = CategoryCatalog(try context.fetch(FetchDescriptor<SpendingCategory>()))
        if existing?.own == true { throw ClassificationError(message: "Manage your own UPI IDs in Wallets.") }
        if let message = validation(existing, rules: rules, catalog: catalog) { throw ClassificationError(message: message) }
        let history = selected.isEmpty ? [] : try context.fetch(FetchDescriptor<Payment>()).filter {
            selected.contains($0.id) && $0.matchesRule(key)
        }
        guard history.count == selected.count else { throw ClassificationError(message: "A match changed. Review the selection again.") }
        try Ledger.save(context) {
            if let existing {
                existing.address = key
                existing.category = category
            } else {
                context.insert(PayeeRule(address: key, category: category, own: false))
            }
            for item in history { item.correct("Category", item.category, category); item.category = category }
        }
    }
}

extension Ledger {
    static func classify(_ item: Payment, in context: ModelContext) throws {
        guard item.kind == .purchase else { return }
        let rules = try context.fetch(FetchDescriptor<PayeeRule>())
        let catalog = CategoryCatalog(try context.fetch(FetchDescriptor<SpendingCategory>()))
        let rule = rules.first { $0.address == item.ruleKey }
        if rule?.own == true {
            item.kind = .transfer
            return
        }
        let proposed = rule?.category ?? Category.suggested(item.name)
        item.category = catalog.active(proposed) ? proposed : Category.unknown
    }
}
