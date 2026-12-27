import Foundation
import SwiftData
import AppIntents

enum LedgerError: LocalizedError {
    case unsupported, unavailable, invalid
    var errorDescription: String? {
        switch self {
        case .unsupported: "Couldn’t identify a completed INR transaction. Check the alert or add it manually."
        case .unavailable: "Couldn’t open the local ledger."
        case .invalid: "Check the payment amount and participants."
        }
    }
}

extension String {
    var clean: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    func field(_ pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: self, range: NSRange(startIndex..., in: self)),
              let range = Range(match.range(at: 1), in: self) else { return nil }
        return String(self[range]).clean
    }
    func matches(_ pattern: String) -> Bool {
        range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

enum BankAlert {
    private static func paymentTime(_ line: String, fallback: Date) -> Date {
        guard let stamp = line.field(#"\bon\s+(\d{1,2}[-/](?:\d{1,2}|[a-z]{3})[-/](?:\d{4}|\d{2})(?:\s+(?:at\s+)?\d{1,2}:\d{2}(?::\d{2})?(?:\s*[ap]m)?)?)\b"#) else { return fallback }
        let clean = stamp.lowercased().replacingOccurrences(of: " at ", with: " ").replacingOccurrences(of: "/", with: "-")
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = Month.calendar.timeZone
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

    static func parse(_ text: String, received: Date = .now) throws -> Payment {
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
        let item = Payment(name, amount, date: paymentTime(line, fallback: received), kind: kind,
                           category: Category.suggested(name), method: upi ? "UPI" : tail.hasPrefix("Card") ? "Card" : "Bank",
                           wallet: tail, payeeID: kind == .purchase ? address : "")
        // A return's own reference identifies the credit. Never deduplicate by its parent.
        let ref = #"(?:upi\s*)?(?:ref(?:erence)?|rrn|utr|txn(?: id|(?=[. :#-]+\d))|transaction id)(?:\s*(?:no|id|number))?[. :#-]*((?!failed\b|reversed\b|refunded\b|number\b|credited\b|debited\b)[0-9a-z][0-9a-z-]{5,39})\b"#
        let original = #"\b(?:original|orig\.?|against|for)\s+(?:(?:txn|transaction)\s+)?"# + ref
        if kind.isReturn { item.originalReference = line.field(original)?.uppercased() ?? "" }
        let eventLine = kind.isReturn ? line.replacingOccurrences(of: original, with: "", options: [.regularExpression, .caseInsensitive]) : line
        item.reference = eventLine.field(#"\b"# + ref)?.uppercased() ?? ""
        item.orderID = line.field(#"\border(?:\s*(?:no|id|number)[. :#-]+|\s*[:#-]\s*|\s+(?=[a-z0-9-]*\d))([a-z0-9][a-z0-9-]{3,47})\b"#)?.uppercased() ?? ""
        if item.reference.matches(#"^\d{13,19}$"#) && card != nil { item.reference = "" }
        item.alertType = kind.rawValue
        item.recordedAt = received
        return item
    }
}

@MainActor enum Ledger {
    static let container = try? makeStore()

    static func makeStore(inMemory: Bool = false) throws -> ModelContainer {
        let store = try ModelContainer(for: Payment.self, PayeeRule.self, SplitGroup.self, WalletAccount.self,
                                       SpendingCategory.self, WalletRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: inMemory))
        return try SpendingCategory.prepare(store)
    }

    static func save(_ context: ModelContext, changes: () throws -> Void) throws {
        do {
            try changes()
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    static func remember(_ item: Payment, in context: ModelContext) throws {
        guard !item.payeeID.isEmpty else { return }
        let rules = try context.fetch(FetchDescriptor<PayeeRule>())
        let own = item.kind == .transfer
        if let rule = rules.first(where: { $0.address == item.payeeID }) {
            if rule.ownerAccountID != nil && !own {
                throw AccountError(message: "This is one of your UPI IDs. Remove it from the wallet before saving a payee rule.")
            }
            if !own && item.category == Category.unknown { context.delete(rule) }
            else { rule.category = item.category; rule.own = own }
        } else if own || item.category != Category.unknown {
            context.insert(PayeeRule(address: item.payeeID, category: item.category, own: own))
        }
    }

    static func capture(_ text: String, source: String, in context: ModelContext) throws -> String {
        let digest = WalletRecord.digest(text)
        let log = WalletRecord("capture", source)
        log.fingerprint = digest
        let item: Payment
        do { item = try BankAlert.parse(text) }
        catch {
            guard text.matches(#"(?:₹|\bINR\b|\bRs\.?)"#),
                  text.matches(#"\b(card|upi|account|a/c|transaction|payment|refund|debit|credit|debited|credited|spent|paid|transferred)\b"#),
                  !text.matches(#"\b(otp|one.time password|verification code|password|pin|cvv)\b"#)
            else { throw error }
            log.kind = "unparsed"
            let prior = try context.fetch(FetchDescriptor<WalletRecord>())
            if !prior.contains(where: { $0.kind == log.kind && $0.fingerprint == digest && !$0.resolved }) {
                try save(context) { context.insert(log) }
            }
            return "Couldn’t confirm a payment. Check the alert in Review."
        }
        item.source = source
        log.value = item.amount
        let accounts = try context.fetch(FetchDescriptor<WalletAccount>())
        // Linking a managed account can insert the candidate into SwiftData before deduplication.
        let account = WalletAccount.match(item, in: accounts, alert: text)
        if item.isDebit, item.payeeID.isEmpty, let account,
           let suffix = text.field(#"\bto\s+(?:(?:your|own)\s+)?(?:bank\s+)?(?:account|a/c|acct)(?: ending(?: in)?)?\s*[x*•. ]*(\d{4})\b"#) {
            let matches = accounts.filter { $0.kind == .bank && $0.lastFour == suffix }
            if matches.count == 1, let destination = matches.first, !destination.archived, destination.id != account.id {
                item.kind = .transfer
                item.name = destination.displayName
            }
        }
        let existing = try context.fetch(FetchDescriptor<Payment>())
        let events = try context.fetch(FetchDescriptor<WalletRecord>())
        if !item.reference.isEmpty, let event = events.first(where: { $0.kind == "capture" && $0.fingerprint == digest && $0.paymentID != nil }),
           let match = existing.first(where: { $0.id == event.paymentID }),
           match.importedAmount != nil || match.corrections?.isEmpty == false {
            try save(context) {
                log.paymentID = match.id
                context.insert(log)
                if !match.source.components(separatedBy: " + ").contains(source) { match.source += " + " + source }
            }
            return "Already recorded"
        }
        let candidates = existing.filter {
            if (($0.event == .cardBill && [.cardBill, .unclear, .credit].contains(item.kind)) ||
                (item.kind == .cardBill && [.unclear, .credit].contains($0.event))) &&
                $0.freeToMatch && !$0.skipMatching && !$0.reviewedCredit && !item.reference.isEmpty &&
                $0.reference == item.reference && $0.amount == item.amount &&
                (($0.wallet.hasPrefix("Card") && item.wallet.hasPrefix("Bank")) ||
                 ($0.wallet.hasPrefix("Bank") && item.wallet.hasPrefix("Card"))) {
                return $0.cardCounterpart == nil || $0.cardCounterpart == item.wallet
            }
            return $0.compatible(with: item, accountID: account?.id)
        }
        let exact = candidates.filter { !item.reference.isEmpty && $0.reference == item.reference }
        if exact.count == 1, let match = exact.first {
            try save(context) {
                log.paymentID = match.id
                context.insert(log)
                if (match.kind == .cardBill || item.kind == .cardBill) && !item.wallet.isEmpty && !match.wallet.isEmpty && item.wallet != match.wallet {
                    match.kind = .cardBill
                    match.alertType = Kind.cardBill.rawValue
                    match.cardCounterpart = item.wallet
                }
                if !match.source.components(separatedBy: " + ").contains(source) { match.source += " + " + source }
                if match.account == nil && match.cardCounterpart != item.wallet { match.account = account }
                if match.originalReference.isEmpty { match.originalReference = item.originalReference }
                if match.orderID.isEmpty { match.orderID = item.orderID }
                if match.freeToMatch && !match.skipMatching && !match.reviewedCredit {
                    if item.kind == .transfer && match.kind == .unclear {
                        match.kind = .transfer
                        match.name = item.name
                    } else if match.kind == .credit && item.kind.isReturn {
                        match.kind = item.kind
                        if match.name == Kind.credit.rawValue { match.name = item.name }
                    } else if match.kind == .unclear && item.kind == .purchase {
                        match.kind = .purchase
                        match.name = item.name
                        match.payeeID = item.payeeID
                        try classify(match, in: context)
                    } else if match.kind == .purchase && match.payeeID.isEmpty && !item.payeeID.isEmpty {
                        match.payeeID = item.payeeID
                        if match.category == Category.unknown { try classify(match, in: context) }
                    } else if match.kind == .credit && match.name == Kind.credit.rawValue {
                        match.name = item.name
                    }
                }
                Intelligence.reconcile(match, in: existing)
            }
            return "Already recorded"
        }
        item.possibleDuplicate = !exact.isEmpty || candidates.contains {
            !$0.possibleDuplicate && $0.resembles(item)
        }
        try classify(item, in: context)
        try save(context) {
            context.insert(item)
            log.paymentID = item.id
            context.insert(log)
            item.account = account
            Intelligence.reconcile(item, in: existing + [item])
        }
        #if os(iOS)
        if item.needsAttention && source != "Pasted alert" && context.container === Ledger.container {
            WalletNotifications.review()
        }
        #endif
        return item.possibleDuplicate ? "Saved for review" : "Recorded"
    }
}

enum AlertSource: String, AppEnum {
    case sms = "SMS"
    case email = "Email"
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Alert source"
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [.sms: "SMS", .email: "Email"]
}

struct RecordBankAlert: AppIntent {
    static var title: LocalizedStringResource = "Record Bank Alert"
    static var description = IntentDescription("Import a single bank SMS or email into Rally on this iPhone.")
    static var openAppWhenRun = false

    @Parameter(title: "Alert text") var text: String
    @Parameter(title: "Source") var origin: AlertSource?

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let container = Ledger.container else { throw LedgerError.unavailable }
        let result = try Ledger.capture(text, source: origin?.rawValue ?? "Shortcuts", in: container.mainContext)
        return .result(value: result)
    }
}
