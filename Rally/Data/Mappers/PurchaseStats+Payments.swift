import Foundation

extension PurchaseStats {
    init(_ items: [Payment], axis: SpendingAxis, month: Month, portion: ((Payment) -> Paise)? = nil) {
        let amounts = items.map { portion?($0) ?? axis.value($0, in: month) }.filter { $0 > 0 }
        total = amounts.reduce(0, +)
        count = amounts.count
    }

}
