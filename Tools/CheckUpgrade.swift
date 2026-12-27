import Foundation
import SwiftData

@main struct Upgrade {
  @MainActor static func main() throws {
    let dir = URL(fileURLWithPath: CommandLine.arguments[1])
    let store = try ModelContainer(
      for: Payment.self, PayeeRule.self, SplitGroup.self, WalletAccount.self, SpendingCategory.self,
      WalletRecord.self,
      configurations: ModelConfiguration(url: dir.appendingPathComponent("upgrade.store")))
    _ = try SpendingCategory.prepare(store)
    let context = store.mainContext
    let backup = dir.appendingPathComponent("before.json")
    if CommandLine.arguments[2] == "seed" {
      let account = WalletAccount(name: "Test", kind: .bank, lastFour: "6789")
      let group = SplitGroup(name: "House", others: ["Sam"])
      let health = SpendingCategory("Medicine", key: "medicine", parent: "Health")
      try Ledger.save(context) {
        context.insert(group)
        context.insert(account)
        context.insert(health)
        context.insert(PayeeRule(address: "pharmacy@upi", category: "medicine", own: false))
      }
      _ = try Ledger.capture(
        "INR 250 debited from A/C XX6789 to pharmacy@upi UPI Ref 123456789012", source: "SMS",
        in: context)
      let p = try context.fetch(FetchDescriptor<Payment>())[0]
      try Ledger.save(context) {
        p.groupID = group.id
        p.shares = [12500, 12500]
        p.notes = "Test"
        p.tags = ["sample"]
      }
      try JSONEncoder().encode(WalletArchive(context)).write(to: backup)
    } else {
      let old = try JSONDecoder().decode(WalletArchive.self, from: Data(contentsOf: backup))
      try old.validate()
      func normalized(_ archive: WalletArchive) throws -> [String: [String]] {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        func rows<T: Encodable>(_ entries: [T]) throws -> [String] {
          try entries.map { String(decoding: try e.encode($0), as: UTF8.self) }.sorted()
        }
        return try [
          "accounts": rows(archive.accounts), "categories": rows(archive.categories),
          "rules": rows(archive.rules), "groups": rows(archive.groups),
          "payments": rows(archive.payments), "records": rows(archive.records),
        ]
      }
      let check = try normalized(old)
      let actual = try normalized(WalletArchive(context))
      precondition(check == actual && actual.values.allSatisfy { !$0.isEmpty })
      let other = try Ledger.makeStore(inMemory: true)
      try old.restore(other.mainContext)
      let restored = try normalized(WalletArchive(other.mainContext))
      precondition(restored == check)
      print("Verified all six persisted entity types and full backup restoration")
    }
    let p = try context.fetch(FetchDescriptor<Payment>())[0]
    precondition(p.account?.lastFour == "6789" && p.category == "medicine" && p.personal == 12500)
    print("Account and category links and group split verified.")
  }
}
