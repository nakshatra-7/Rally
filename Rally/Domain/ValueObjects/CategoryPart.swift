import Foundation

struct CategoryPart: Codable, Identifiable {
    var id = UUID()
    var key: String
    var amount: Paise
}
