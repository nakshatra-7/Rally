import Foundation
import SwiftData

@MainActor enum Ledger {
    static let container = try? makeStore()

    static func makeStore(inMemory: Bool = false) throws -> ModelContainer {
        let store = try ModelContainer(for: Payment.self, PayeeRule.self, SplitGroup.self, WalletAccount.self,
                                       SpendingCategory.self, WalletRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: inMemory))
        return try SpendingCategory.prepare(store)
    }

    static func save(_ context: ModelContext, changes: () throws -> Void) throws {
        do {
            try changes()
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

}
