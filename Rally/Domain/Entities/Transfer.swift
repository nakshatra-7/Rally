import Foundation

struct Transfer: Identifiable, Equatable {
    var id: String { "\(from)-\(to)" }
    let from: Int
    let to: Int
    let amount: Paise
}
