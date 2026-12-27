import SwiftUI

extension SpendingCategory {
    static let palette: [(String, Color)] = [
        ("Jade", .jade), ("Blue", .blue), ("Indigo", .indigo), ("Purple", .purple),
        ("Pink", .pink), ("Orange", .orange), ("Teal", .teal), ("Gray", .gray)
    ]
    var tint: Color { Self.palette.first { $0.0 == colorName }?.1 ?? .jade }
}


enum RallyTheme {
    static var summaryGradient: LinearGradient {
        LinearGradient(colors: [.summaryStart, .summaryEnd], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
