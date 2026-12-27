import Foundation

extension Payment: MatchablePayment {
    var linkedAccountID: UUID? { account?.id }
    var freeToMatch: Bool {
        !possibleDuplicate && groupID == nil && originalID == nil && peerID == nil
    }
}

struct RepaymentMatch: Identifiable {
    let group: SplitGroup
    let from: Int
    let to: Int
    let limit: Paise
    let nameMatch: Bool
    var id: String { "\(group.id)-\(from)-\(to)" }
    var title: String { "\(group.name) · \(group.members[from]) → \(group.members[to])" }
}

enum Intelligence {
    static func duplicateTargets(_ item: Payment, in items: [Payment]) -> [Payment] {
        guard item.possibleDuplicate, item.mergedIntoID == nil else { return [] }
        return items.filter {
            !$0.possibleDuplicate && $0.compatible(with: item, accountID: item.account?.id)
                && ($0.resembles(item) || (!item.reference.isEmpty && $0.reference == item.reference))
        }
    }

    static func merge(_ item: Payment, into target: Payment, in items: [Payment]) throws {
        guard duplicateTargets(item, in: items).contains(where: { $0.id == target.id }) else { throw LedgerError.invalid }
        item.mergedIntoID = target.id
        reconcile(target, in: items)
    }

    static func purchases(for credit: Payment, in items: [Payment], automatic: Bool = false) -> [Payment] {
        guard credit.freeToMatch, credit.kind.isReturn || credit.kind == .credit else { return [] }
        let book = ReturnBook(items)
        let evidence = credit.originalReference.isEmpty ? credit.reference : credit.originalReference
        // An email may be the only copy of the charge carrying a reference.
        let mergedMatches = Set(items.compactMap { $0.reference == evidence ? $0.mergedIntoID : nil })
        return items.filter { purchase in
            guard purchase.kind == .purchase, purchase.payer == 0, !purchase.possibleDuplicate,
                  purchase.peerID == nil,
                  purchase.recordedAt == purchase.date || credit.recordedAt == credit.date ||
                      Month.calendar.startOfDay(for: purchase.date) <= Month.calendar.startOfDay(for: credit.date),
                  purchase.funded - book.returned(purchase) >= credit.amount,
                  credit.kind != .reversal || purchase.amount == credit.amount else { return false }
            if !automatic { return true }
            guard credit.kind.isReturn, !credit.skipMatching,
                  purchase.account == nil || credit.account == nil || purchase.account?.id == credit.account?.id,
                  purchase.wallet.isEmpty || credit.wallet.isEmpty || purchase.wallet == credit.wallet ||
                      (credit.account != nil && purchase.account?.id == credit.account?.id),
                  credit.orderID.isEmpty || purchase.orderID.isEmpty || credit.orderID == purchase.orderID,
                  credit.originalReference.isEmpty || purchase.reference.isEmpty || credit.originalReference == purchase.reference
            else { return false }
            return (!evidence.isEmpty && (purchase.reference == evidence || mergedMatches.contains(purchase.id))) ||
                (!credit.orderID.isEmpty && credit.orderID == purchase.orderID)
        }.sorted { $0.date > $1.date }
    }

    static func link(_ credit: Payment, to purchase: Payment, in items: [Payment]) throws {
        guard purchases(for: credit, in: items).contains(where: { $0.id == purchase.id }) else { throw LedgerError.invalid }
        if credit.kind == .credit {
            credit.previousType = credit.type
            credit.kind = .refund
        }
        credit.originalID = purchase.id
    }

    static func reconcile(_ item: Payment, in items: [Payment]) {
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
        guard item.freeToMatch, !item.reference.isEmpty, item.account != nil else { return }
        let candidates = items.filter {
            $0.freeToMatch && !$0.skipMatching && $0.reference == item.reference && $0.amount == item.amount
                && $0.account != nil && ($0.kind == .credit || [.unclear, .purchase, .transfer].contains($0.kind))
        }
        guard candidates.count == 2, candidates.contains(where: { $0.id == item.id }),
              let credit = candidates.first(where: { $0.kind == .credit && !$0.reviewedCredit }),
              let debit = candidates.first(where: { [.unclear, .purchase, .transfer].contains($0.kind) }),
              credit.account?.id != debit.account?.id, ReturnBook(items).returned(debit) == 0 else { return }
        for leg in candidates {
            leg.previousType = leg.type
            leg.peerID = leg.id == credit.id ? debit.id : credit.id
            leg.kind = .transfer
        }
    }

    static func repayments(_ item: Payment, groups: [SplitGroup], items: [Payment]) -> [RepaymentMatch] {
        guard item.freeToMatch, [.credit, .unclear, .purchase].contains(item.kind),
              item.method != "Group", item.method != "Card", ReturnBook(items).returned(item) == 0 else { return [] }
        let incoming = item.kind == .credit
        var results: [RepaymentMatch] = []
        for group in groups where !group.archived {
            let balances = group.balances(items)
            let direct = group.directPayments ? GroupLedger(group, payments: items).direct : []
            for i in group.members.indices.dropFirst() {
                let from = incoming ? i : 0
                let to = incoming ? 0 : i
                let limit = group.directPayments
                    ? direct.first { $0.from == from && $0.to == to }?.amount ?? 0
                    : min(-balances[from], balances[to])
                guard limit >= item.amount else { continue }
                let name = group.members[i].clean.lowercased()
                results.append(RepaymentMatch(group: group, from: from, to: to, limit: limit,
                    nameMatch: item.name.clean.lowercased() == name))
            }
        }
        return results.sorted {
            if $0.nameMatch != $1.nameMatch { return $0.nameMatch }
            if $0.limit != $1.limit { return $0.limit < $1.limit }
            return $0.title < $1.title
        }
    }

    static func confirm(_ match: RepaymentMatch, for item: Payment, in items: [Payment]) throws {
        guard repayments(item, groups: [match.group], items: items).contains(where: { $0.id == match.id }) else {
            throw LedgerError.invalid
        }
        item.previousType = item.type
        item.kind = .settlement
        item.groupID = match.group.id
        item.payer = match.from
        item.receiver = match.to
    }

    static func unlink(_ item: Payment, in items: [Payment]) {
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
