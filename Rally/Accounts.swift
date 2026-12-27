import Foundation
import SwiftData

enum AccountKind: String, CaseIterable {
    case credit = "Credit card"
    case debit = "Debit card"
    case bank = "Bank account"
    case cash = "Cash"

    var symbol: String {
        switch self {
        case .credit: "creditcard.fill"
        case .debit: "creditcard"
        case .bank: "building.columns.fill"
        case .cash: "banknote.fill"
        }
    }

    func supports(_ method: String) -> Bool {
        switch method {
        case "UPI": self == .bank || self == .credit
        case "Bank": self == .bank
        case "Card": self == .credit || self == .debit
        case "Cash": self == .cash
        default: true
        }
    }
}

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

struct AccountDraft {
    var name = ""
    var kind: AccountKind = .credit
    var issuer = ""
    var lastFour = ""
    var addresses = ""

    init(_ account: WalletAccount? = nil, rules: [PayeeRule] = []) {
        guard let account else { return }
        name = account.name
        kind = account.kind
        issuer = account.issuer
        lastFour = account.lastFour
        addresses = rules.filter { $0.ownerAccountID == account.id }.map(\.address).sorted().joined(separator: ", ")
    }

    var ids: [String] {
        guard kind.supports("UPI") else { return [] }
        return addresses.lowercased().components(separatedBy: CharacterSet(charactersIn: ",\n"))
            .map(\.clean).filter { !$0.isEmpty }
    }

    func validation(existing: WalletAccount?, accounts: [WalletAccount], rules: [PayeeRule]) -> String? {
        if name.clean.isEmpty { return "Enter a wallet name." }
        if name.matches(#"(?:[0-9][ -]?){8,}"#) || issuer.matches(#"(?:[0-9][ -]?){8,}"#) {
            return "Use a nickname and only the last four digits."
        }
        if accounts.contains(where: { $0.id != existing?.id && $0.name.lowercased() == name.clean.lowercased() }) {
            return "Choose a different wallet name."
        }
        if kind != .cash && !lastFour.isEmpty && !lastFour.matches(#"^[0-9]{4}$"#) {
            return "Use exactly four digits or leave the field empty."
        }
        if Set(ids).count != ids.count { return "Enter each UPI ID once." }
        for id in ids {
            if !id.matches(#"^[a-z0-9._-]+@[a-z0-9_-]+$"#) { return "Check the UPI ID \(id)." }
            if let rule = rules.first(where: { $0.address == id }) {
                if let owner = rule.ownerAccountID, owner != existing?.id { return "\(id) belongs to another wallet." }
                if !rule.own { return "\(id) has a payee rule. Delete it in Merchant rules before adding it as your own." }
            }
        }
        return nil
    }

    @MainActor func save(_ existing: WalletAccount?, in context: ModelContext) throws -> WalletAccount {
        let rules = try context.fetch(FetchDescriptor<PayeeRule>())
        let accounts = try context.fetch(FetchDescriptor<WalletAccount>())
        if let reason = validation(existing: existing, accounts: accounts, rules: rules) {
            throw AccountError(message: reason)
        }
        let account = existing ?? WalletAccount(name: name.clean, kind: kind)
        try Ledger.save(context) {
            if existing == nil { context.insert(account) }
            account.name = name.clean
            account.issuer = kind == .cash ? "" : issuer.clean
            account.lastFour = kind == .cash ? "" : lastFour
            for rule in rules where rule.ownerAccountID == account.id && !ids.contains(rule.address) {
                context.delete(rule)
            }
            for id in ids {
                let rule = rules.first { $0.address == id } ?? PayeeRule(address: id, category: Category.unknown, own: true)
                if rule.modelContext == nil { context.insert(rule) }
                rule.ownerAccountID = account.id
            }
        }
        return account
    }
}

struct AccountError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct WalletMonth {
    let items: [Payment]
    let purchases: Paise
    let refunds: Paise

    init(_ account: WalletAccount, date: Date, payments: [Payment]) {
        let range = Month.calendar.dateInterval(of: .month, for: date)!
        items = payments.filter {
            $0.mergedIntoID == nil && $0.account?.id == account.id && $0.date >= range.start && $0.date < range.end
        }
        purchases = items.reduce(0) { $0 + $1.funded }
        refunds = items.filter { $0.kind.isReturn && !$0.possibleDuplicate }.reduce(0) { $0 + $1.amount }
    }
}
