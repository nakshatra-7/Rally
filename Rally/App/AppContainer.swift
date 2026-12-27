import Foundation
import SwiftData

@MainActor enum AppContainer {
    static let store: ModelContainer? = {
        #if DEBUG && targetEnvironment(simulator)
        let process = ProcessInfo.processInfo
        if process.arguments.contains("-RallyUITests") || process.environment["XCTestConfigurationFilePath"] != nil {
            return try? Ledger.makeStore(inMemory: true)
        }
        #endif
        return Ledger.container
    }()
}

/// The intent and the manual import screen share the same recording pipeline.
/// Demo and test stores supply their own contexts and never send notifications.
@MainActor extension Ledger {
    static func capture(_ text: String, source: String, in context: ModelContext) throws -> String {
        let record = RecordTransaction(repository: SwiftDataTransactionRepository(context: context))
        let outcome = try record(text, source: source)
        #if os(iOS)
        if case .recorded(_, true) = outcome, source != "Pasted alert", context.container === container {
            WalletNotifications.review()
        }
        #endif
        return outcome.message
    }
}
