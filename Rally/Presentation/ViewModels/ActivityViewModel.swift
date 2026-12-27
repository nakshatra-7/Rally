import Foundation

struct ActivityFilters {
    var wallet: UUID?
    var group: UUID?
    var category = ""
    var method = ""
    var source = ""
    var type = ""
    var minimum = ""
    var maximum = ""
    var useDates = false
    var start = SpendingReport.start(of: .now)
    var end = Date.now
    var active: Bool {
        wallet != nil || group != nil || useDates || ![category,method,source,type,minimum,maximum].allSatisfy(\.isEmpty)
    }
    func includes(_ item: Payment, _ catalog: CategoryCatalog) -> Bool {
        let calendar = Month.calendar
        if useDates && (item.date < calendar.startOfDay(for: start) || item.date >= calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: end))!) { return false }
        if let wallet, item.account?.id != wallet { return false }
        if let group, item.groupID != group { return false }
        if !category.isEmpty && !item.categoryKeys.contains(where: { $0 == category || catalog.root($0) == category }) { return false }
        return (source.isEmpty || item.source.components(separatedBy: " + ").contains(source)) &&
            (type.isEmpty || item.type == type) && (method.isEmpty || item.method == method) &&
            item.amount >= (Paise.parse(minimum) ?? 0) && item.amount <= (Paise.parse(maximum) ?? .max)
    }
}

struct ActivityViewModel {
    let matches: [Payment]
    let days: [Date: [Payment]]

    init(payments: [Payment], catalog: CategoryCatalog, returns: ReturnBook,
         review: Bool, search: String, filters: ActivityFilters) {
        matches = payments.filter { item in
            guard (!review || returns.needsReview(item)), filters.includes(item, catalog) else { return false }
            if search.isEmpty { return true }
            var fields = [item.name, item.wallet, item.walletLabel, item.method, item.source, item.reference, item.payeeID]
            fields += [item.account?.issuer ?? "", item.originalReference, item.orderID, item.notes ?? "", item.type]
            fields += item.categoryKeys.map(catalog.path) + (item.tags ?? [])
            return fields.joined(separator: " ").localizedCaseInsensitiveContains(search)
        }
        days = Dictionary(grouping: matches) { Month.calendar.startOfDay(for: $0.date) }
    }
}
