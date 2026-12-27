import Foundation

enum Screen: Hashable { case home, activity, spending, groups }
enum Editor: String, Identifiable {
    case manual, capture, demo
    var id: String { rawValue }
}


struct AppRouter {
    var screen: Screen = .home
    var editor: Editor?
    var review = false
    var showBalances = false

    mutating func showActivity(needsReview: Bool) {
        review = needsReview
        screen = .activity
    }
}
