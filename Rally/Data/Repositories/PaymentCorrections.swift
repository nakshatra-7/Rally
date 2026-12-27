import Foundation
import SwiftData

extension Payment {
    var parts: [CategoryPart] {
        guard let categoryData, let parts = try? JSONDecoder().decode([CategoryPart].self, from: categoryData) else { return [] }
        return parts
    }
    var categoryKeys: [String] { categoryData == nil ? [category] : parts.map(\.key) }

    func correct(_ field: String, _ old: String, _ new: String) {
        guard old != new else { return }
        let time = SpendingReport.label(.now, format: "d MMM yyyy HH:mm")
        corrections = (corrections ?? []) + ["\(time) · \(field)\n\(old.isEmpty ? "—" : old) → \(new.isEmpty ? "—" : new)"]
    }

    // Divide the net cost (or funded amount) in the same ratio as the gross basket.
    func portions(_ total: Paise) -> [String: Paise] {
        guard categoryData != nil, amount > 0 else { return [category: total] }
        var result: [String: Paise] = [:]
        var gross: Paise = 0
        var used: Paise = 0
        for part in parts {
            gross += part.amount
            let end = amount.dividingFullWidth(gross.multipliedFullWidth(by: total)).quotient
            result[part.key, default: 0] += end - used
            used = end
        }
        return result
    }

    func revise(name newName: String, amount newAmount: Paise, date newDate: Date, method newMethod: String,
                notes newNotes: String, tags newTags: [String], categories: [CategoryPart], expected: Paise?,
                items: [Payment]) throws {
        let linked = ReturnBook(items).returned(self)
        guard !newName.clean.isEmpty, newAmount > 0, newAmount <= 999999999999, newDate <= .now,
              (newAmount == amount || (freeToMatch && linked == 0 && !items.contains { $0.mergedIntoID == id })),
              newMethod == method || (account == nil && freeToMatch && payeeID.isEmpty) else {
            throw GroupError("Check the amount and date. Unlink related payments or edit a shared bill in its group first.")
        }
        guard expected == nil || (kind == .purchase && expected! > 0 && expected! <= newAmount && expected! <= (contributions?.first ?? newAmount)) else {
            throw GroupError("An expected return cannot exceed your payment.")
        }
        if kind == .purchase {
            guard !categories.isEmpty, categories.allSatisfy({ $0.amount > 0 }),
                  Set(categories.map(\.key)).count == categories.count,
                  categories.reduce(Paise(0), { $0 + $1.amount }) == newAmount else {
                throw GroupError("Choose distinct categories and allocate the full amount.")
            }
            func describe(_ parts: [CategoryPart]) -> String {
                parts.map { "\($0.key) \($0.amount.money)" }.joined(separator: ", ")
            }
            correct("Allocation", describe(parts.isEmpty ? [CategoryPart(key: category, amount: amount)] : parts), describe(categories))
            category = categories[0].key
            categoryData = categories.count > 1 ? try JSONEncoder().encode(categories) : nil
        }
        correct("Name", name, newName.clean)
        correct("Amount", amount.money, newAmount.money)
        correct("Date", date.formatted(), newDate.formatted())
        correct("Method", method, newMethod)
        correct("Note", notes ?? "", newNotes.clean)
        correct("Tags", (tags ?? []).joined(separator: ", "), newTags.joined(separator: ", "))
        correct("Expected refund", expectedRefund?.money ?? "", expected?.money ?? "")
        if newAmount != amount && recordedAt != nil && importedAmount == nil { importedAmount = amount }
        name = newName.clean
        amount = newAmount
        date = newDate
        method = newMethod
        notes = newNotes.clean
        tags = newTags
        expectedRefund = expected
        expectedSince = expected == nil ? nil : expectedSince ?? .now
    }
}
