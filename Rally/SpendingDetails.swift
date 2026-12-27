import SwiftUI

struct SpendingDetails: View {
    var source = ReportSource()
    let date: Date
    let axis: SpendingAxis
    let key: String
    var paid: Bool? = nil
    @State private var fewer = 0

    var body: some View {
        let report = source.report(date, paid: paid)
        if let row = report.rows(axis).first(where: { $0.id == key }) {
            List {
                Section {
                    LabeledContent(report.month.name, value: row.now.total.money).font(.headline)
                    Text(row.now.description).font(.subheadline).foregroundStyle(.secondary)
                    if !report.previous.purchases.isEmpty {
                        LabeledContent(report.comparisonPeriod, value: row.before.total.money)
                        Text(row.before.description).font(.subheadline).foregroundStyle(.secondary)
                        if let explanation = row.explanation {
                            Label(explanation, systemImage: "chart.line.uptrend.xyaxis")
                                .font(.subheadline).foregroundStyle(Color.jade)
                        }
                    }
                } header: { Text(paid.map { $0 ? "Purchases I funded" : "My share" } ?? axis.basis) }
                if row.now.count > 0 && (axis == .category || axis == .merchant) && paid != true {
                    Section {
                        Stepper("\(fewer) fewer purchases", value: $fewer, in: 0...row.now.count)
                        let saving = min(row.now.total, Int64(fewer) * row.now.average)
                        LabeledContent("Potential reduction", value: saving.money)
                        LabeledContent("Revised total", value: (row.now.total - saving).money)
                    } header: { Text("What if?") } footer: { Text("At this month’s average cost, before replacement purchases.") }
                }
                HistoryBars(points: report.trend(for: row), current: report.current)
                if axis == .group, let id = UUID(uuidString: key) {
                    GroupStatement(values: report.group(id))
                }
                if !row.items.isEmpty {
                    components(row, report: report)
                    Section("Purchases") {
                        ForEach(row.items) { payment in
                            PaymentLink(item: payment)
                            let counted = report.counted(payment, axis: axis, id: key)
                            if counted != payment.amount {
                                LabeledContent("Included here", value: counted.money).font(.caption)
                            }
                        }
                    }
                }
            }.navigationTitle(row.title).navigationBarTitleDisplayMode(.inline)
        } else {
            ContentUnavailableView("No matching payments", systemImage: "tray")
        }
    }

    @ViewBuilder private func components(_ row: SpendingRow, report: SpendingReport) -> some View {
        switch axis {
        case .category:
            categoryTotals(row, report: report)
            amounts("Merchants", row: row, report: report) { $0.name.normalizedMerchant.capitalized }
            if row.items.contains(where: { $0.groupID != nil }) {
                Section("Included in this category") {
                    ForEach(source.groups) { group in
                        let amount = row.items.filter { $0.groupID == group.id }.reduce(Paise(0)) {
                            let total = SpendingAxis.group.value($1, in: report.month, paid: paid)
                            return $0 + $1.portions(total).filter { report.catalog.root($0.key) == key }.values.reduce(0, +)
                        }
                        if amount > 0 { LabeledContent(group.name, value: amount.money) }
                    }
                }
            }
        case .wallet, .method:
            if axis == .wallet {
                amounts("How I paid", row: row, report: report) { $0.method }
            } else {
                amounts("Wallets", row: row, report: report) { $0.walletLabel }
            }
            let gross = row.items.reduce(Paise(0)) { $0 + $1.funded }
            let returned = row.items.reduce(Paise(0)) { $0 + report.month.returns.returned($1) }
            let groupPaid = row.items.reduce(Paise(0)) { sum, item in
                let book = report.month.returns
                return sum + (book.funding(item, shares: book.shares(item)).first ?? 0)
            }
            Section("After returns") {
                LabeledContent("Linked returns", value: returned.money)
                LabeledContent("Net purchases funded", value: (gross - returned).money)
                if groupPaid > 0 { LabeledContent("Of which shared", value: groupPaid.money) }
            }
        case .group, .merchant:
            categoryTotals(row, report: report)
        }
    }

    private func categoryTotals(_ row: SpendingRow, report: SpendingReport) -> some View {
        var sums: [String: Paise] = [:]
        for item in row.items {
            let total = axis.value(item, in: report.month, paid: paid)
            for (part, amount) in item.portions(total) where axis != .category || report.catalog.root(part) == key {
                sums[part, default: 0] += amount
            }
        }
        return Section(axis == .category ? "Subcategories" : "Categories") {
            ForEach(sums.keys.sorted(), id: \.self) { id in
                LabeledContent(report.catalog.path(id), value: sums[id, default: 0].money)
            }
        }
    }

    private func amounts(_ title: String, row: SpendingRow, report: SpendingReport,
                         by label: (Payment) -> String) -> some View {
        let values = row.items.reduce(into: [String: Paise]()) { result, item in
            result[label(item), default: 0] += report.counted(item, axis: axis, id: key)
        }
        let names = values.keys.sorted {
            if values[$0] == values[$1] { return $0 < $1 }
            return values[$0, default: 0] > values[$1, default: 0]
        }
        return Section(title) {
            ForEach(names, id: \.self) { name in
                LabeledContent(name, value: values[name, default: 0].money)
            }
        }
    }
}

private struct GroupStatement: View {
    let values: GroupMonth
    private func balance(_ amount: Paise) -> String {
        if amount == 0 { return "Even" }
        return amount > 0 ? "I get \(amount.money)" : "I owe \((-amount).money)"
    }
    var body: some View {
        Section {
            LabeledContent("Opening balance", value: balance(values.opening))
            LabeledContent("Shared costs I funded", value: values.funded.money)
            LabeledContent("My share", value: values.share.money)
            LabeledContent("Repayments received", value: values.received.money)
            LabeledContent("Repayments sent", value: values.sent.money)
            LabeledContent("Closing balance", value: balance(values.closing)).bold()
        } header: { Text("Group balance") } footer: {
            Text("Balances include earlier bills and reflect linked returns, even when received later.")
        }
        if !values.settlements.isEmpty {
            Section("Repayments") {
                ForEach(values.settlements) { PaymentLink(item: $0) }
            }
        }
    }
}
