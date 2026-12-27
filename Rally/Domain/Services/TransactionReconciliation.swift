import Foundation

/// The domain changes links in place. The repository owns persistence and rollback.
protocol ReconcilablePayment: AnyObject, MatchablePayment, RefundablePayment {
    var kind: Kind { get set }
    var originalID: UUID? { get set }
    var previousType: String? { get set }
    var type: String { get set }
    var groupID: UUID? { get set }
    var payer: Int { get set }
    var receiver: Int? { get set }
    var peerID: UUID? { get set }
    var mergedIntoID: UUID? { get set }
    var skipMatching: Bool { get set }
    var reviewedCredit: Bool { get }
    var funded: Paise { get }
}

extension ReconcilablePayment {
    var freeToMatch: Bool {
        !possibleDuplicate && groupID == nil && originalID == nil && peerID == nil
    }
}

enum Intelligence {
    static func duplicateTargets<P: ReconcilablePayment>(_ item: P, in items: [P]) -> [P] {
        guard item.possibleDuplicate, item.mergedIntoID == nil else { return [] }
        return items.filter {
            !$0.possibleDuplicate && $0.compatible(with: item, accountID: item.linkedAccountID)
                && ($0.resembles(item) || (!item.reference.isEmpty && $0.reference == item.reference))
        }
    }

    static func merge<P: ReconcilablePayment>(_ item: P, into target: P, in items: [P]) throws {
        guard duplicateTargets(item, in: items).contains(where: { $0.id == target.id }) else { throw LedgerError.invalid }
        item.mergedIntoID = target.id
        reconcile(target, in: items)
    }

    static func purchases<P: ReconcilablePayment>(for credit: P, in items: [P], automatic: Bool = false) -> [P] {
        guard credit.freeToMatch, credit.kind.isReturn || credit.kind == .credit else { return [] }
        let book = ReturnBook(items)
        let evidence = credit.originalReference.isEmpty ? credit.reference : credit.originalReference
        // An email may be the only copy of the charge carrying a reference.
        let mergedMatches = Set(items.compactMap { $0.reference == evidence ? $0.mergedIntoID : nil })
        return items.filter { purchase in
            guard purchase.kind == .purchase, purchase.payer == 0, !purchase.possibleDuplicate,
                  purchase.peerID == nil,
                  purchase.recordedAt == purchase.date || credit.recordedAt == credit.date ||
                      ReportingCalendar.calendar.startOfDay(for: purchase.date) <= ReportingCalendar.calendar.startOfDay(for: credit.date),
                  purchase.funded - book.returned(purchase) >= credit.amount,
                  credit.kind != .reversal || purchase.amount == credit.amount else { return false }
            if !automatic { return true }
            guard credit.kind.isReturn, !credit.skipMatching,
                  purchase.linkedAccountID == nil || credit.linkedAccountID == nil || purchase.linkedAccountID == credit.linkedAccountID,
                  purchase.wallet.isEmpty || credit.wallet.isEmpty || purchase.wallet == credit.wallet ||
                      (credit.linkedAccountID != nil && purchase.linkedAccountID == credit.linkedAccountID),
                  credit.orderID.isEmpty || purchase.orderID.isEmpty || credit.orderID == purchase.orderID,
                  credit.originalReference.isEmpty || purchase.reference.isEmpty || credit.originalReference == purchase.reference
            else { return false }
            return (!evidence.isEmpty && (purchase.reference == evidence || mergedMatches.contains(purchase.id))) ||
                (!credit.orderID.isEmpty && credit.orderID == purchase.orderID)
        }.sorted { $0.date > $1.date }
    }

    static func link<P: ReconcilablePayment>(_ credit: P, to purchase: P, in items: [P]) throws {
        guard purchases(for: credit, in: items).contains(where: { $0.id == purchase.id }) else { throw LedgerError.invalid }
        if credit.kind == .credit {
            credit.previousType = credit.type
            credit.kind = .refund
        }
        credit.originalID = purchase.id
    }

    static func reconcile<P: ReconcilablePayment>(_ item: P, in items: [P]) {
        guard !item.possibleDuplicate, !item.skipMatching, item.originalID == nil, item.peerID == nil else { return }
        if item.kind.isReturn || item.kind == .purchase {
            var references = Set(items.filter { $0.mergedIntoID == item.id }.map(\.reference))
            references.insert(item.reference)
            references.remove("")
            let credits = item.kind.isReturn ? [item] : items.filter {
                $0.kind.isReturn && $0.originalID == nil &&
                ((references.contains($0.originalReference) || references.contains($0.reference)) ||
                 (!item.orderID.isEmpty && $0.orderID == item.orderID))
            }.sorted {
                if $0.date != $1.date { return $0.date < $1.date }
                if $0.reference != $1.reference { return $0.reference < $1.reference }
                return ($0.recordedAt ?? $0.date) < ($1.recordedAt ?? $1.date)
            }
            for credit in credits {
                let matches = purchases(for: credit, in: items, automatic: true)
                if matches.count == 1 { credit.originalID = matches[0].id }
            }
        }

        // Pair two posted legs only when the user owns both accounts.
        guard item.freeToMatch, !item.reference.isEmpty, item.linkedAccountID != nil else { return }
        let candidates = items.filter {
            $0.freeToMatch && !$0.skipMatching && $0.reference == item.reference && $0.amount == item.amount
                && $0.linkedAccountID != nil && ($0.kind == .credit || [.unclear, .purchase, .transfer].contains($0.kind))
        }
        guard candidates.count == 2, candidates.contains(where: { $0.id == item.id }),
              let credit = candidates.first(where: { $0.kind == .credit && !$0.reviewedCredit }),
              let debit = candidates.first(where: { [.unclear, .purchase, .transfer].contains($0.kind) }),
              credit.linkedAccountID != debit.linkedAccountID, ReturnBook(items).returned(debit) == 0 else { return }
        for leg in candidates {
            leg.previousType = leg.type
            leg.peerID = leg.id == credit.id ? debit.id : credit.id
            leg.kind = .transfer
        }
    }

    static func unlink<P: ReconcilablePayment>(_ item: P, in items: [P]) {
        if item.kind == .settlement && item.previousType != nil {
            item.groupID = nil
            item.payer = 0
            item.receiver = nil
        }
        item.originalID = nil
        for leg in items where leg.id == item.id || leg.id == item.peerID || leg.peerID == item.id {
            if let previous = leg.previousType { leg.type = previous }
            leg.previousType = nil
            leg.peerID = nil
            leg.skipMatching = true
        }
    }
}
