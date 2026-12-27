import SwiftUI
import SwiftData

struct ReportSource: DynamicProperty {
    @Query(sort: \Payment.date, order: .reverse) var payments: [Payment]
    @Query var groups: [SplitGroup]
    @Environment(\.categoryCatalog) var catalog

    func report(_ date: Date, paid: Bool? = nil) -> SpendingReport {
        var report = SpendingReport(date, payments: payments, groups: groups, catalog: catalog)
        report.paidBasis = paid
        return report
    }
}
