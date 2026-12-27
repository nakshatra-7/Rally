import Foundation
import SwiftData

@Model final class WalletAccount {
    @Attribute(.unique) var id: UUID
    var name: String
    var type: String
    var issuer: String
    var lastFour: String
    var archived = false

    init(name: String, kind: AccountKind, issuer: String = "", lastFour: String = "") {
        self.id = UUID()
        self.name = name
        self.type = kind.rawValue
        self.issuer = issuer
        self.lastFour = lastFour
    }

    var kind: AccountKind { AccountKind(rawValue: type) ?? .bank }
    var displayName: String { lastFour.isEmpty ? name : "\(name) ••\(lastFour)" }

    // Keep the original source text on Payment, including after a rename or reassignment.
    static func match(_ item: Payment, in accounts: [WalletAccount], alert: String = "") -> WalletAccount? {
        guard item.canAssignWallet else { return nil }
        let source = item.wallet.clean.lowercased()
        let eligible = accounts.filter { $0.kind.supports(item.method) }
        if source.isEmpty {
            let active = eligible.filter { !$0.archived }
            return item.method == "Cash" && active.count == 1 ? active.first : nil
        }
        let last = source.field(#"(?:^|[\s•*x])([0-9]{4})$"#)
        guard let last else {
            let named = eligible.filter { !$0.archived && $0.name.lowercased() == source }
            return named.count == 1 ? named.first : nil
        }
        let matches = eligible.filter { account in
            guard account.lastFour == last else { return false }
            if source.hasPrefix("bank ••") { return account.kind == .bank }
            if source.hasPrefix("card ••") {
                if alert.matches(#"\bcredit card\b"#) { return account.kind == .credit }
                if alert.matches(#"\bdebit card\b"#) { return account.kind == .debit }
                return account.kind == .credit || account.kind == .debit
            }
            return true
        }
        // An archived card can share its suffix with a new one. Keep it in the ambiguity check.
        if matches.count == 1 { return matches.first.flatMap { $0.archived ? nil : $0 } }
        let named = matches.filter { account in
            let issuer = account.issuer.lowercased()
            return account.displayName.lowercased() == source ||
                (!issuer.isEmpty && (source.hasPrefix(issuer + " ") ||
                    alert.matches(#"\b"# + NSRegularExpression.escapedPattern(for: issuer) + #"\b"#)))
        }
        return named.count == 1 && !named[0].archived ? named[0] : nil
    }
}
