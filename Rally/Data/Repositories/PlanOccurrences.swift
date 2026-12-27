import Foundation
import SwiftData

extension WalletRecord {
    func due(_ month: Date) -> Date {
        let start = SpendingReport.start(of: month)
        let length = Month.calendar.range(of: .day, in: .month, for: start)!.count
        return Month.calendar.date(byAdding: .day, value: min(length, max(1, plan?.day ?? 1)) - 1, to: start)!
    }

    func matches(_ month: Date, items: [Payment], records: [WalletRecord]) -> [Payment] {
        guard let plan else { return [] }
        let taken = Set(records.filter { $0.kind == "occurrence" && $0.owner != id }.compactMap(\.paymentID))
        return items.filter {
            $0.kind == .purchase && !$0.possibleDuplicate && $0.mergedIntoID == nil && !taken.contains($0.id)
                && $0.groupID == owner && $0.payer == plan.payer
                && Month.calendar.isDate($0.date, equalTo: month, toGranularity: .month)
                && ($0.name.normalizedMerchant == title.normalizedMerchant || ($0.amount == value && $0.category == plan.category))
        }.sorted { abs($0.date.timeIntervalSince(due(month))) < abs($1.date.timeIntervalSince(due(month))) }
    }

    func occurrence(_ month: Date, items: [Payment], records: [WalletRecord]) -> WalletRecord? {
        records.first { record in
            record.kind == "occurrence" && record.owner == id &&
            Month.calendar.isDate(record.date, equalTo: month, toGranularity: .month) &&
            (record.paymentID == nil || items.contains { $0.id == record.paymentID && !$0.possibleDuplicate &&
                $0.kind == .purchase && $0.groupID == owner && Month.calendar.isDate($0.date, equalTo: month, toGranularity: .month) })
        }
    }

    @MainActor func resolve(_ month: Date, with item: Payment?, context: ModelContext) throws {
        let records = try context.fetch(FetchDescriptor<WalletRecord>())
        guard plan != nil, item == nil || (item!.kind == .purchase && item!.groupID == owner && !item!.possibleDuplicate &&
            Month.calendar.isDate(item!.date, equalTo: month, toGranularity: .month) &&
            !records.contains { $0.kind == "occurrence" && $0.owner != id && $0.paymentID == item?.id }) else {
            throw GroupError("Choose an unclaimed purchase in the same group and month.")
        }
        for prior in records where prior.kind == "occurrence" && prior.owner == id &&
            Month.calendar.isDate(prior.date, equalTo: month, toGranularity: .month) { context.delete(prior) }
        context.insert(WalletRecord("occurrence", item == nil ? "Skipped" : "Matched", date: due(month), owner: id, paymentID: item?.id))
    }
}
