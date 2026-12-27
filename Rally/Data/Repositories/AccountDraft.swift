import Foundation
import SwiftData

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
