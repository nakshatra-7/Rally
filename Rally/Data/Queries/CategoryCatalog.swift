import Foundation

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
