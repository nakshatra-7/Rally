import Foundation

enum BankAlert {
    private static func paymentTime(_ line: String, fallback: Date) -> Date {
        guard let stamp = line.field(#"\bon\s+(\d{1,2}[-/](?:\d{1,2}|[a-z]{3})[-/](?:\d{4}|\d{2})(?:\s+(?:at\s+)?\d{1,2}:\d{2}(?::\d{2})?(?:\s*[ap]m)?)?)\b"#) else { return fallback }
        let clean = stamp.lowercased().replacingOccurrences(of: " at ", with: " ").replacingOccurrences(of: "/", with: "-")
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = ReportingCalendar.calendar.timeZone
        formatter.isLenient = false
        let month = clean.matches(#"-[a-z]{3}-"#) ? "MMM" : "M"
        let year = clean.matches(#"-\d{4}\b"#) ? "yyyy" : "yy"
        var format = "d-\(month)-\(year)"
        if clean.contains(":") {
            let ampm = clean.hasSuffix("m")
            format += ampm ? " h:mm" : " H:mm"
            if clean.filter({ $0 == ":" }).count == 2 { format += ":ss" }
            if ampm { format += clean.contains(" am") || clean.contains(" pm") ? " a" : "a" }
        }
        formatter.dateFormat = format
        return formatter.date(from: clean) ?? fallback
    }

    static func parse(_ text: String, received: Date = .now) throws -> BankTransaction {
        let line = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).clean
        guard line.count <= 3000,
              !line.matches(#"\b(otp|one.time password|verification code|declined|unsuccessful|pending|scheduled|mandate|request(?:ed)?|due date|will be|not debited|not credited|could not|attempted|not reversed|not refunded|refund initiated|refund failed|reversal failed)\b"#),
              (!line.matches(#"\bfailed\b"#) || line.matches(#"\b(reversed|refunded|reversal credited)\b"#)),
              let raw = line.field(#"(?:₹|\bINR|\bRs\.?)\s*([0-9]+(?:,[0-9]+)*(?:\.[0-9]{1,2})?)(?![0-9]|[,.]\d)"#),
              let amount = Paise.parse(raw.replacingOccurrences(of: ",", with: "")) else {
            throw LedgerError.unsupported
        }
        let vpa = #"([a-z0-9._-]+@[a-z0-9_-]+)\b"#
        let destination = line.field(#"\bto\s+(?:(?:vpa|upi id)\s*[:\-]?\s*)?"# + vpa)
        let fallback = line.matches(#"\bfrom\s+(?:vpa|upi id)"#) ? nil :
            line.field(#"(?:\b(?:vpa|upi id)\s*[:\-]?\s*|\bUPI/)"# + vpa)
        let address = (destination ?? fallback)?.lowercased() ?? ""
        let upi = !address.isEmpty || line.matches(#"\b(UPI|VPA)\b"#)
        let card = line.field(#"\b(?:credit |debit )?card(?: no\.?| ending(?: in)?)?\s*[:\-]?\s*[x*•. ]*(\d{4})\b"#)
        let bank = line.field(#"\b(?:a/c|acct|account)(?: no\.?| ending(?: in)?)?\s*[:\-]?\s*[x*•. ]*(\d{4})\b"#)
        var tail = card.map { "Card ••\($0)" } ?? bank.map { "Bank ••\($0)" } ?? ""
        let merchant = line.field(#"\b(?:at|paid to|trf to|transferred to|to|towards)\s+([a-z][a-z0-9&' ._@-]{0,64}?)(?=\s+(?:on|via|using|ref|upi|avl|available|bal|info|txn|vpa|not|from|if|at|for|dated|utr|rrn|order|original)\b|[,;()]|[. ]*$)"#)
        let kind: Kind
        if line.matches(#"\b(reversed|reversal credited|reversal successful)\b"#) ||
            (line.matches(#"\breversal\b"#) && line.matches(#"\bcredited\b"#)) {
            kind = .reversal
        } else if line.matches(#"\brefunded\b"#) ||
            (line.matches(#"\brefund\b"#) && line.matches(#"\b(credited|received)\b"#)) {
            kind = .refund
        } else if line.matches(#"(?:card (?:bill )?payment (?:of .* )?received|paid .*credit card bill|debited .*credit card bill)"#) {
            kind = .cardBill
        } else if line.matches(#"\b(credited|received)\b"#) {
            kind = .credit
        } else if line.matches(#"\b(spent|paid|debited|sent|transferred|charged|purchase of)\b"#) {
            kind = merchant != nil || !address.isEmpty || line.matches(#"\b(spent|purchase of)\b"#) ? .purchase : .unclear
        } else { throw LedgerError.unsupported }

        if kind == .cardBill, let bank, line.matches(#"\b(?:paid|debited)\b"#) { tail = "Bank ••\(bank)" }
        let sender = line.field(#"\bfrom\s+(?!a/c|account|acct|card)([a-z][a-z0-9&' ._@-]{0,64}?)(?=\s+(?:to|on|via|using|ref|upi|avl|available|bal|info|txn|vpa|not|if|at|for|dated|utr|rrn|order|original)\b|[,;()]|[. ]*$)"#)
        let rawName = kind == .credit || kind.isReturn ? (sender ?? kind.rawValue) :
            (merchant ?? (address.isEmpty ? kind.rawValue : address))
        let name = rawName.matches(#"(?:\d[ -]?){12,19}"#) ? kind.rawValue : rawName
        var item = BankTransaction(name: name, amount: amount, date: paymentTime(line, fallback: received), kind: kind,
                           category: Category.suggested(name), method: upi ? "UPI" : tail.hasPrefix("Card") ? "Card" : "Bank",
                           wallet: tail, payeeID: kind == .purchase ? address : "", recordedAt: received)
        // A return's own reference identifies the credit. Never deduplicate by its parent.
        let ref = #"(?:upi\s*)?(?:ref(?:erence)?|rrn|utr|txn(?: id|(?=[. :#-]+\d))|transaction id)(?:\s*(?:no|id|number))?[. :#-]*((?!failed\b|reversed\b|refunded\b|number\b|credited\b|debited\b)[0-9a-z][0-9a-z-]{5,39})\b"#
        let original = #"\b(?:original|orig\.?|against|for)\s+(?:(?:txn|transaction)\s+)?"# + ref
        if kind.isReturn { item.originalReference = line.field(original)?.uppercased() ?? "" }
        let eventLine = kind.isReturn ? line.replacingOccurrences(of: original, with: "", options: [.regularExpression, .caseInsensitive]) : line
        item.reference = eventLine.field(#"\b"# + ref)?.uppercased() ?? ""
        item.orderID = line.field(#"\border(?:\s*(?:no|id|number)[. :#-]+|\s*[:#-]\s*|\s+(?=[a-z0-9-]*\d))([a-z0-9][a-z0-9-]{3,47})\b"#)?.uppercased() ?? ""
        if item.reference.matches(#"^\d{13,19}$"#) && card != nil { item.reference = "" }
        return item
    }
}
