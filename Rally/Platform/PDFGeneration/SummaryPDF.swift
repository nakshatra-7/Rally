import SwiftUI
import UniformTypeIdentifiers
import UIKit

// Freeze only the numbers and display labels for the share sheet. Never export raw alerts.
struct SummaryPDF: Transferable {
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
