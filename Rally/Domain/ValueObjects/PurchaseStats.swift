import Foundation

struct PurchaseStats {
    let total: Paise
    let count: Int

    var average: Paise { count == 0 ? 0 : (total + Int64(count / 2)) / Int64(count) }
    var description: String {
        count == 0 ? "No purchases" : "\(count) \(count == 1 ? "purchase" : "purchases") averaging \(average.money)"
    }
}
