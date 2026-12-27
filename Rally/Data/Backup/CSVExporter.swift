import Foundation

extension WalletArchive {
    static func csv(_ payments: [Payment], catalog: CategoryCatalog) -> String {
        func escape(_ text: String) -> String {
            let safe = "=+-@".contains(text.clean.first ?? " ") ? "'" + text : text
            return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let book = ReturnBook(payments)
        var rows = ["Date IST,Payee,Type,Amount INR,My spending INR,Funded INR,Categories,Method,Wallet,Source,Status,Tags,Notes"]
        for item in payments where item.mergedIntoID == nil {
            let categories = item.portions(item.amount).map { "\(catalog.path($0.key)) \($0.value.entry)" }.sorted().joined(separator: " | ")
            var fields = [SpendingReport.label(item.date, format: "yyyy-MM-dd HH:mm:ss"), item.name, item.type,
                          item.amount.entry, book.cost(item).entry, item.funded.entry, item.kind == .purchase ? categories : ""]
            fields += [item.method, item.walletLabel, item.source, item.label, (item.tags ?? []).joined(separator: " "), item.notes ?? ""]
            rows.append(fields.map(escape).joined(separator: ","))
        }
        return rows.joined(separator: "\r\n")
    }
}
