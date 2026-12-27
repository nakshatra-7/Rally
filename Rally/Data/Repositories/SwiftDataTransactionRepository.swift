import Foundation
import SwiftData

@MainActor struct SwiftDataTransactionRepository: TransactionRepository {
    let context: ModelContext

    func holdForReview(_ text: String, source: String) throws {
        let digest = WalletRecord.digest(text)
        let log = WalletRecord("unparsed", source)
        log.fingerprint = digest
        let prior = try context.fetch(FetchDescriptor<WalletRecord>())
        if !prior.contains(where: { $0.kind == log.kind && $0.fingerprint == digest && !$0.resolved }) {
            try Ledger.save(context) { context.insert(log) }
        }
    }

    func record(_ transaction: BankTransaction, text: String, source: String) throws -> CaptureOutcome {
        let item = transaction.makePayment()
        let digest = WalletRecord.digest(text)
        let log = WalletRecord("capture", source)
        log.fingerprint = digest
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
            try Ledger.save(context) {
                log.paymentID = match.id
                context.insert(log)
                if !match.source.components(separatedBy: " + ").contains(source) { match.source += " + " + source }
            }
            return .existing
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
            try Ledger.save(context) {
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
                        try Ledger.classify(match, in: context)
                    } else if match.kind == .purchase && match.payeeID.isEmpty && !item.payeeID.isEmpty {
                        match.payeeID = item.payeeID
                        if match.category == Category.unknown { try Ledger.classify(match, in: context) }
                    } else if match.kind == .credit && match.name == Kind.credit.rawValue {
                        match.name = item.name
                    }
                }
                Intelligence.reconcile(match, in: existing)
            }
            return .existing
        }
        item.possibleDuplicate = !exact.isEmpty || candidates.contains {
            !$0.possibleDuplicate && $0.resembles(item)
        }
        try Ledger.classify(item, in: context)
        try Ledger.save(context) {
            context.insert(item)
            log.paymentID = item.id
            context.insert(log)
            item.account = account
            Intelligence.reconcile(item, in: existing + [item])
        }
        return .recorded(duplicate: item.possibleDuplicate, needsReview: item.needsAttention)
    }
}
