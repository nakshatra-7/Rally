import Foundation
import SwiftData

typealias Paise = Int64

extension Int64 {
    var money: String {
        (Decimal(self) / 100).formatted(.currency(code: "INR").locale(Locale(identifier: "en_IN"))
            .precision(.fractionLength(self % 100 == 0 ? 0 : 2)))
    }

    var entry: String {
        NSDecimalNumber(decimal: Decimal(self) / 100).stringValue
    }

    static func parse(_ text: String) -> Paise? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.wholeMatch(of: /[0-9]{1,10}(?:\.[0-9]{1,2})?/) != nil,
              let value = Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX")),
              value > 0 else { return nil }
        return NSDecimalNumber(decimal: value * 100).int64Value
    }
}

enum Category {
    static let unknown = "Uncategorized"
    static let list = ["Groceries", "Dining", "Shopping", "Clothing", "Health", "Transport", "Rent",
                       "Utilities", "Household", "Subscriptions", "Entertainment", "Personal care", "Other", unknown]
    static func suggested(_ name: String) -> String {
        let words = Set(name.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
        if !words.isDisjoint(with: ["blinkit", "zepto", "instamart"]) { return "Groceries" }
        if !words.isDisjoint(with: ["zomato", "swiggy"]) { return "Dining" }
        if !words.isDisjoint(with: ["amazon", "flipkart"]) { return "Shopping" }
        if !words.isDisjoint(with: ["uber", "ola"]) { return "Transport" }
        return unknown
    }
}

enum Kind: String, CaseIterable {
    case purchase = "Purchase"
    case transfer = "Self-transfer"
    case cardBill = "Card bill payment"
    case credit = "Incoming payment"
    case refund = "Refund"
    case reversal = "Reversal"
    case unclear = "Purpose unknown"
    case settlement = "Group repayment"

    var isReturn: Bool { self == .refund || self == .reversal }
}

@Model final class Payment {
    @Attribute(.unique) var id: UUID
    var date: Date
    var recordedAt: Date?
    var name: String
    var amount: Paise
    var category: String
    var type: String
    var method: String
    var wallet: String
    var account: WalletAccount?
    var payeeID: String
    var reference: String = ""
    var source: String = "Manual"
    var possibleDuplicate = false
    var groupID: UUID?
    var payer = 0
    var shares: [Paise] = []
    // Existing single-payer bills continue to use payer. Contributions are shared amounts only.
    var contributions: [Paise]?
    var splitRecipe: Data?
    var groupNote: String?
    var receiver: Int?
    var originalID: UUID?
    var originalReference: String = ""
    var orderID: String = ""
    var alertType: String?
    var previousType: String?
    var peerID: UUID?
    var mergedIntoID: UUID?
    var skipMatching = false
    var reviewedCredit = false
    var notes: String?
    var tags: [String]?
    var categoryData: Data?
    var expectedRefund: Paise?
    var expectedSince: Date?
    var importedAmount: Paise?
    var cardCounterpart: String?
    var corrections: [String]?

    init(_ name: String, _ amount: Paise, date: Date = .now, kind: Kind = .purchase,
         category: String = Category.unknown, method: String = "UPI", wallet: String = "", payeeID: String = "") {
        id = UUID()
        self.date = date
        self.name = name
        self.amount = amount
        self.category = category
        type = kind.rawValue
        self.method = method
        self.wallet = wallet
        self.payeeID = payeeID.lowercased()
    }

    var kind: Kind {
        get { Kind(rawValue: type) ?? .unclear }
        set { type = newValue.rawValue }
    }

    var shared: Paise { shares.reduce(0, +) }
    var personal: Paise {
        guard kind == .purchase, !possibleDuplicate else { return 0 }
        return (payer == 0 ? amount - shared : 0) + (shares.first ?? 0)
    }
    var funded: Paise {
        guard kind == .purchase, !possibleDuplicate else { return 0 }
        return contributions?.first ?? (payer == 0 ? amount : 0)
    }
    var walletLabel: String { account?.displayName ?? (wallet.isEmpty ? method : wallet) }
    var canAssignWallet: Bool { mergedIntoID == nil && peerID == nil && payer == 0 && kind != .settlement }
    var label: String { possibleDuplicate ? "Possible duplicate" : kind == .purchase ? (categoryData == nil ? category : "Mixed purchase") : type }
    var needsAttention: Bool {
        guard mergedIntoID == nil else { return false }
        return possibleDuplicate || kind == .unclear || (kind == .purchase && categoryKeys.contains(Category.unknown))
            || (kind.isReturn && originalID == nil) || (kind == .credit && !reviewedCredit)
    }
}

@Model final class PayeeRule {
    @Attribute(.unique) var address: String
    var category: String
    var own: Bool
    var ownerAccountID: UUID?
    init(address: String, category: String, own: Bool) {
        self.address = address
        self.category = category
        self.own = own
    }
}

@Model final class SplitGroup {
    @Attribute(.unique) var id: UUID
    var name: String
    // The owner is always member zero. Preserve the order for historical allocations.
    var members: [String]
    var inactive: [Int]?
    var shareName: String?
    var directPayments = false
    var archived = false
    init(name: String, others: [String]) {
        id = UUID()
        self.name = name
        members = ["You"] + others
    }

    func balances(_ payments: [Payment]) -> [Paise] {
        let returns = ReturnBook(payments)
        var net = Array(repeating: Paise(0), count: members.count)
        for item in payments where item.groupID == id && !item.possibleDuplicate && item.mergedIntoID == nil {
            if item.kind == .settlement, let receiver = item.receiver {
                net[item.payer] += item.amount
                net[receiver] -= item.amount
            } else if item.kind == .purchase {
                let shares = returns.shares(item)
                for (i, value) in returns.funding(item, shares: shares).enumerated() { net[i] += value }
                for index in shares.indices { net[index] -= shares[index] }
            }
        }
        return net
    }
}

struct Transfer: Identifiable, Equatable {
    var id: String { "\(from)-\(to)" }
    let from: Int
    let to: Int
    let amount: Paise
}

enum Split {
    // Each weight is bounded by the editor so multiplying by a paise amount fits Int64.
    static func divide(_ amount: Paise, weights: [Int64]) -> [Paise]? {
        guard amount > 0, amount <= .max / 10000, weights.allSatisfy({ (0...10000).contains($0) }) else { return nil }
        let total = weights.reduce(0, +)
        guard total > 0 else { return nil }
        var shares = weights.map { amount * $0 / total }
        let remainders = weights.map { amount * $0 % total }
        let priority = weights.indices.sorted {
            remainders[$0] == remainders[$1] ? $0 < $1 : remainders[$0] > remainders[$1]
        }
        for index in priority.prefix(Int(amount - shares.reduce(0, +))) { shares[index] += 1 }
        return shares
    }

    static func settle(_ balances: [Paise]) -> [Transfer] {
        var net = balances
        var result: [Transfer] = []
        while let low = net.min(), let high = net.max(), low < 0, high > 0,
              let from = net.firstIndex(of: low), let to = net.firstIndex(of: high) {
            let amount = min(-low, high)
            result.append(Transfer(from: from, to: to, amount: amount))
            net[from] += amount
            net[to] -= amount
        }
        return result
    }
}

struct Month {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }
    let purchases: [Payment]
    let returns: ReturnBook
    let name: String

    init(_ date: Date, _ items: [Payment]) {
        let period = Self.calendar.dateInterval(of: .month, for: date)!
        purchases = items.filter {
            $0.date >= period.start && $0.date < period.end && $0.kind == .purchase && !$0.possibleDuplicate
        }
        returns = ReturnBook(items)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_IN")
        formatter.timeZone = Self.calendar.timeZone
        formatter.dateFormat = "MMMM yyyy"
        name = formatter.string(from: date)
    }
    func cost(_ item: Payment) -> Paise { returns.cost(item) }
    var spent: Paise { purchases.reduce(0) { $0 + cost($1) } }
    var paid: Paise { purchases.reduce(0) { $0 + $1.funded } }
    var categories: [String: Paise] {
        purchases.reduce(into: [:]) { result, payment in
            for (key, amount) in payment.portions(cost(payment)) { result[key, default: 0] += amount }
        }
    }
}
