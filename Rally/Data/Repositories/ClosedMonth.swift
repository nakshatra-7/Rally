import Foundation
import SwiftData

struct ClosedMonth: Codable {
    let frozen: Date
    let text: String
    let detailed: String
    let names: [String]
    let balances: [Paise]
    let ids: [UUID]
    let predecessor: UUID?
    let adjustments: [Paise]

    init(_ ledger: GroupLedger, catalog: CategoryCatalog, previous: WalletRecord?, adjustment: [Paise]) {
        frozen = .now
        names = ledger.group.members
        balances = ledger.members.map(\.closing)
        ids = ledger.entries.map(\.id)
        predecessor = previous?.id
        adjustments = adjustment
        let stamp = SpendingReport.label(frozen, format: "d MMM yyyy HH:mm")
        var foot = "\nFinalized \(stamp) IST"
        if let previous {
            for i in adjustment.indices where adjustment[i] != 0 {
                let name = i == 0 ? ledger.group.shareName ?? "Me" : ledger.group.members[i]
                foot += "\n\(name) · correction since \(SpendingReport.label(previous.date)) \(adjustment[i].money)"
            }
        }
        text = ledger.summary(catalog: catalog, detailed: false) + foot
        detailed = ledger.summary(catalog: catalog, detailed: true) + foot
    }

    static func adjustments(_ previous: WalletRecord?, group: SplitGroup, payments: [Payment]) -> [Paise] {
        guard let previous, let saved = previous.snapshot else { return [] }
        let updated = GroupLedger(group, payments: payments, month: previous.date)
        return group.members.indices.map { i in
            updated.members[i].closing - (saved.balances.indices.contains(i) ? saved.balances[i] : 0)
        }
    }

    @MainActor static func freeze(_ group: SplitGroup, month: Date, catalog: CategoryCatalog, context: ModelContext) throws {
        let start = SpendingReport.start(of: month)
        let entries = try context.fetch(FetchDescriptor<WalletRecord>())
        let prior = entries.filter { $0.kind == "closed" && $0.owner == group.id }.max { $0.date < $1.date }
        guard start <= Date.now, prior == nil || prior!.date < start else {
            throw GroupError("That period is already closed. Choose a later month.")
        }
        let payments = try context.fetch(FetchDescriptor<Payment>())
        if entries.contains(where: { $0.owner == group.id && $0.plan?.recurring == true && !$0.resolved &&
            SpendingReport.start(of: $0.date) <= start && $0.occurrence(start, items: payments, records: entries) == nil }) {
            throw GroupError("Record, match or skip missing bills before finalizing.")
        }
        let ledger = GroupLedger(group, payments: payments, month: start)
        let adjustment = adjustments(prior, group: group, payments: payments)
        let snapshot = ClosedMonth(ledger, catalog: catalog, previous: prior, adjustment: adjustment)
        let record = WalletRecord("closed", group.name, date: start, owner: group.id, data: try JSONEncoder().encode(snapshot))
        try Ledger.save(context) { context.insert(record) }
    }
}
