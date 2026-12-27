import Foundation
import SwiftData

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
