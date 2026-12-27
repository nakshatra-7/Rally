import Foundation
import SwiftData

extension SplitGroup {
    func isActive(_ index: Int) -> Bool { !(inactive ?? []).contains(index) }

    @MainActor func record(_ transfer: Transfer, on date: Date, note: String, in context: ModelContext) throws {
        let items = try context.fetch(FetchDescriptor<Payment>())
        let ledger = GroupLedger(self, payments: items)
        guard !archived, transfer.amount > 0, date <= .now, transfer.amount <= ledger.limit(from: transfer.from, to: transfer.to) else {
            throw GroupError("The open balance has changed. Check the amount and participants.")
        }
        let item = Payment("\(members[transfer.from]) → \(members[transfer.to])", transfer.amount,
                           date: date, kind: .settlement, method: "Group")
        item.groupID = id
        item.payer = transfer.from
        item.receiver = transfer.to
        item.groupNote = note.clean.isEmpty ? nil : note.clean
        try Ledger.save(context) { context.insert(item) }
    }
}
