import Foundation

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

enum RuleKind: String, CaseIterable {
    case merchant = "Merchant"
    case upi = "UPI ID"
    func key(_ text: String) -> String {
        self == .upi ? text.clean.lowercased() : "merchant:" + text.normalizedMerchant
    }
}


enum Categorization {
    static func resolve(merchant: String, saved: String?, own: Bool, active: (String) -> Bool) -> (Kind, String?) {
        if own { return (.transfer, nil) }
        let proposed = saved ?? Category.suggested(merchant)
        return (.purchase, active(proposed) ? proposed : Category.unknown)
    }
}
