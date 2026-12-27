import Foundation
import SwiftData

@MainActor extension Ledger {
    static func remember(_ item: Payment, in context: ModelContext) throws {
        guard !item.payeeID.isEmpty else { return }
        let rules = try context.fetch(FetchDescriptor<PayeeRule>())
        let own = item.kind == .transfer
        if let rule = rules.first(where: { $0.address == item.payeeID }) {
            if rule.ownerAccountID != nil && !own {
                throw AccountError(message: "This is one of your UPI IDs. Remove it from the wallet before saving a payee rule.")
            }
            if !own && item.category == Category.unknown { context.delete(rule) }
            else { rule.category = item.category; rule.own = own }
        } else if own || item.category != Category.unknown {
            context.insert(PayeeRule(address: item.payeeID, category: item.category, own: own))
        }
    }

    static func classify(_ item: Payment, in context: ModelContext) throws {
        guard item.kind == .purchase else { return }
        let rules = try context.fetch(FetchDescriptor<PayeeRule>())
        let catalog = CategoryCatalog(try context.fetch(FetchDescriptor<SpendingCategory>()))
        let rule = rules.first { $0.address == item.ruleKey }
        let (kind, category) = Categorization.resolve(
            merchant: item.name, saved: rule?.category, own: rule?.own == true, active: catalog.active
        )
        item.kind = kind
        if let category { item.category = category }
    }
}
