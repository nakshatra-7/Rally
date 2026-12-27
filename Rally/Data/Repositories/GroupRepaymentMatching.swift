import Foundation

extension Payment: ReconcilablePayment {
    var linkedAccountID: UUID? { account?.id }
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

extension Intelligence {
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
}
