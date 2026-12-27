import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import UIKit

struct MonthlySummary: View {
    private var source = ReportSource()
    @Query private var records: [WalletRecord]
    @State private var date: Date

    init(date: Date) { _date = State(initialValue: date) }

    var body: some View {
        let report = source.report(date)
        List {
            MonthNavigation(date: $date, payments: source.payments)
            let failures = records.filter { $0.kind == "unparsed" && !$0.resolved && SpendingReport.start(of: $0.date) == report.start }
            let tracked = Set(report.month.purchases.map(\.id))
            let revisions = source.payments.filter { $0.kind.isReturn && !$0.possibleDuplicate && $0.date >= report.end && $0.originalID.map(tracked.contains) == true }
            if !failures.isEmpty || !report.review.isEmpty || !revisions.isEmpty {
                Section("Review status") {
                    NavigationLink { ReviewCenter() } label: {
                        LabeledContent("Unconfirmed alerts", value: "\(failures.count)")
                    }
                    LabeledContent("Unreviewed spending", value: report.review.reduce(Paise(0)) { $0 + report.month.cost($1) }.money)
                    if !revisions.isEmpty {
                        DisclosureGroup("Revised by later credits") {
                            ForEach(revisions) { PaymentLink(item: $0) }
                        }
                    }
                }
            }
            if report.activity.isEmpty {
                ContentUnavailableView("No activity recorded", systemImage: "calendar",
                                       description: Text("Choose another month to see its summary."))
            } else {
                Section {
                    SpendingHero(report: report)
                    SpendingEquation(report: report)
                    let stats = PurchaseStats(report.month.purchases, axis: .category, month: report.month)
                    Text(stats.description).font(.subheadline)
                }
                ForEach([SpendingAxis.category, .wallet, .group]) { axis in
                    let rows = report.activeRows(report.rows(axis))
                    if !rows.isEmpty {
                        Section(axis.basis) {
                            ForEach(rows.prefix(3)) { row in
                                NavigationLink {
                                    SpendingDetails(date: report.start, axis: axis, key: row.id)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        LabeledContent(row.title, value: row.now.total.money)
                                        if axis == .category && row.delta != 0 && !report.previous.purchases.isEmpty {
                                            Text("\(abs(row.delta).money) \(row.delta > 0 ? "more" : "less") than \(report.comparisonPeriod)")
                                                .font(.caption).foregroundStyle(.secondary)
                                        } else if axis == .group, let id = UUID(uuidString: row.id) {
                                            let closing = report.group(id).closing
                                            Text(closing == 0 ? "Settled" : "Closing balance · \(closing > 0 ? "I get" : "I owe") \(abs(closing).money)")
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                            if rows.count > 3 {
                                DisclosureGroup("Other \(axis.rawValue.lowercased()) · \(rows.dropFirst(3).reduce(Paise(0)) { $0 + $1.now.total }.money)") {
                                    ForEach(rows.dropFirst(3)) { row in
                                        NavigationLink {
                                            SpendingDetails(date: report.start, axis: axis, key: row.id)
                                        } label: { LabeledContent(row.title, value: row.now.total.money) }
                                    }
                                }
                            }
                        }
                    }
                }
                Section {
                    if !report.review.isEmpty {
                        NavigationLink("Review \(report.review.count) entries") {
                            List(report.review) { PaymentLink(item: $0) }.navigationTitle("Needs review")
                        }
                    }
                    ShareLink(item: SummaryPDF(report), preview: SharePreview("\(report.month.name) · Rally")) {
                        Label("Save or share PDF", systemImage: "square.and.arrow.up")
                    }
                } footer: {
                    Text("Your summary updates when you edit a payment or link a return. The PDF contains aggregate totals and category, wallet and group names.")
                }
            }
        }.listSectionSpacing(16).contentMargins(.top, 8, for: .scrollContent)
        .navigationTitle("Monthly summary").navigationBarTitleDisplayMode(.inline)
    }
}

// Freeze only the numbers and display labels for the share sheet. Never export raw alerts.
private struct SummaryPDF: Transferable {
    struct Block {
        let title: String
        let lines: [(String, String)]
    }
    let month: String
    let period: String
    let total: String
    let comparison: String
    let insight: String
    let blocks: [Block]
    let footer: String

    init(_ report: SpendingReport) {
        month = report.month.name
        period = report.period
        total = report.month.spent.money
        comparison = report.comparison
        insight = report.highlight ?? ""
        var sections = [Block(title: "How it adds up", lines: [
            ("Purchases I funded", report.month.paid.money),
            ("Others’ shares I covered", "− " + report.covered.money),
            ("My shares others covered", "+ " + report.borrowed.money),
            ("My refunds and reversals", "− " + report.returned.money)
        ])]
        for axis in [SpendingAxis.category, .wallet, .group] {
            let rows = report.rows(axis).filter { $0.now.total > 0 }
            var lines = rows.prefix(3).map { ($0.title, $0.now.total.money) }
            if rows.count > 3 {
                lines.append(("Other \(axis.rawValue.lowercased())", rows.dropFirst(3).reduce(Paise(0)) { $0 + $1.now.total }.money))
            }
            if lines.isEmpty { lines.append(("None recorded", Paise(0).money)) }
            sections.append(Block(title: axis.rawValue + "  ·  " + axis.basis, lines: lines))
        }
        blocks = sections
        footer = "INR  /  India time     ·     \(report.review.count) entries awaiting review     ·     Linked returns adjust the purchase month."
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { summary in
            await summary.render()
        }.suggestedFileName { "Rally - \($0.month).pdf" }
    }

    @MainActor private func render() -> Data {
        let ink = UIColor(red: 0.07, green: 0.18, blue: 0.15, alpha: 1)
        let green = UIColor(red: 0.05, green: 0.32, blue: 0.26, alpha: 1)
        func text(_ string: String, at y: CGFloat, x: CGFloat = 36, width: CGFloat = 523,
                  size: CGFloat = 12, bold: Bool = false, color: UIColor = .black, right: Bool = false) {
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            style.alignment = right ? .right : .left
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular),
                .foregroundColor: color, .paragraphStyle: style
            ]
            (string as NSString).draw(in: CGRect(x: x, y: y, width: width, height: size * 1.4), withAttributes: attributes)
        }
        return UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842)).pdfData { page in
            page.beginPage()
            text("RALLY    /    MONTHLY SUMMARY", at: 30, size: 11, bold: true, color: green)
            text(period, at: 30, size: 11, color: green, right: true)
            text(month, at: 54, size: 23, bold: true, color: ink)
            green.setFill()
            UIBezierPath(roundedRect: CGRect(x: 36, y: 100, width: 523, height: 123), cornerRadius: 12).fill()
            text("My spending", at: 114, x: 52, size: 11, color: .white)
            text(total, at: 130, x: 52, size: 29, bold: true, color: .white)
            text(comparison, at: 171, x: 52, width: 490, color: .white)
            text(insight, at: 192, x: 52, width: 490, size: 11, color: .white)
            var y: CGFloat = 246
            for block in blocks {
                text(block.title, at: y, size: 13, bold: true, color: green)
                y += 22
                page.cgContext.setFillColor(green.withAlphaComponent(0.24).cgColor)
                page.cgContext.fill(CGRect(x: 36, y: y, width: 523, height: 1))
                y += 8
                for (name, amount) in block.lines {
                    text(name, at: y, width: 338, color: ink)
                    text(amount, at: y, x: 375, width: 184, bold: true, color: ink, right: true)
                    y += 22
                }
                y += 16
            }
            text(footer, at: 802, size: 10, color: green)
        }
    }
}
