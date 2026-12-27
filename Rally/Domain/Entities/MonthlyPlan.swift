import Foundation

struct MonthlyPlan: Codable {
    var day: Int
    var category: String
    var payer: Int
    var recipe: BillRecipe?
    var recurring: Bool
    var reminder: Bool
}
