import SwiftUI
import SwiftData

struct SpendingHero: View {
    let report: SpendingReport

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("My spending").font(.subheadline.weight(.medium))
                Spacer()
                Text(report.period).font(.caption).opacity(0.85)
            }
            Text(report.month.spent.money).font(.system(.largeTitle, design: .rounded, weight: .bold))
                .monospacedDigit().minimumScaleFactor(0.55).lineLimit(1)
            Text(report.comparison).font(.subheadline).opacity(0.9)
            if let insight = report.highlight {
                Divider().overlay(.white.opacity(0.3)).padding(.vertical, 5)
                Text(insight).font(.subheadline.weight(.medium))
            }
        }.padding(19).foregroundStyle(.white)
            .listRowInsets(EdgeInsets())
            .listRowBackground(LinearGradient(colors: [.summaryStart, .summaryEnd], startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}

struct SpendingEquation: View {
    let report: SpendingReport
    var body: some View {
        DisclosureGroup("Why I paid \(report.month.paid.money)") {
            LabeledContent("Purchases I funded", value: report.month.paid.money)
            LabeledContent("Others’ shares I covered", value: "− " + report.covered.money)
            LabeledContent("My shares others covered", value: "+ " + report.borrowed.money)
            LabeledContent("My refunds and reversals", value: "− " + report.returned.money)
            LabeledContent("My spending", value: report.month.spent.money).bold()
            Text("Linked returns adjust the original purchase month. Repayments affect group balances only.")
                .font(.caption).foregroundStyle(.secondary)
        }.font(.subheadline).monospacedDigit()
    }
}

struct HistoryBars: View {
    let points: [MonthPoint]
    let current: Bool
    var select: ((Date) -> Void)?

    var body: some View {
        let peak = max(1, points.map(\.amount).max() ?? 1)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Six months").font(.headline)
                Spacer()
                if current { Text("Final bar through today").font(.caption).foregroundStyle(.secondary) }
            }
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(points) { point in
                    let selected = point.id == points.last?.id
                    Button { select?(point.id) } label: {
                        VStack(spacing: 6) {
                            Text(point.recorded ? compact(point.amount) : "–")
                                .font(.caption2.monospacedDigit()).minimumScaleFactor(0.65).lineLimit(1)
                            RoundedRectangle(cornerRadius: 5)
                                .fill(Color.jade.opacity(selected ? 1 : 0.35))
                                .frame(height: max(3, 62 * CGFloat(point.amount) / CGFloat(peak)))
                                .padding(.horizontal, 3)
                            Text(point.label).font(.caption.weight(selected ? .bold : .regular))
                        }.frame(maxWidth: .infinity).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).disabled(select == nil)
                    .accessibilityLabel(SpendingReport.label(point.id))
                    .accessibilityValue(point.recorded ? point.amount.money : "No purchases")
                }
            }
        }.padding(.vertical, 6)
    }

    private func compact(_ amount: Paise) -> String {
        if amount >= 10000000 { return String(format: "₹%.1fL", Double(amount) / 10000000) }
        if amount >= 100000 { return String(format: "₹%.1fk", Double(amount) / 100000) }
        return amount.money
    }
}
