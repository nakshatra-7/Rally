import SwiftUI
import SwiftData

@main
struct RallyApp: App {
    var body: some Scene {
        WindowGroup {
            if let store = AppContainer.store {
                PrivateRally().modelContainer(store)
            } else {
                ContentUnavailableView("Ledger unavailable", systemImage: "lock", description: Text("Unlock your iPhone and reopen Rally."))
            }
        }
    }
}
