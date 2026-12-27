import SwiftData
import Foundation

// Value snapshots maintain the original identifiers, without copying SwiftData store files.
struct WalletArchive: Codable {
    let version: Int
    let created: Date
    let accounts: [WalletAccountData]
    let categories: [SpendingCategoryData]
    let groups: [SplitGroupData]
    let rules: [PayeeRuleData]
    let payments: [PaymentData]
    let records: [WalletRecordData]

    @MainActor init(_ context: ModelContext) throws {
        version = 1
        created = .now
        accounts = try context.fetch(FetchDescriptor<WalletAccount>()).map(WalletAccountData.init)
        categories = try context.fetch(FetchDescriptor<SpendingCategory>()).map(SpendingCategoryData.init)
        groups = try context.fetch(FetchDescriptor<SplitGroup>()).map(SplitGroupData.init)
        rules = try context.fetch(FetchDescriptor<PayeeRule>()).map(PayeeRuleData.init)
        payments = try context.fetch(FetchDescriptor<Payment>()).map(PaymentData.init)
        records = try context.fetch(FetchDescriptor<WalletRecord>()).map(WalletRecordData.init)
    }

    @MainActor func restore(_ context: ModelContext) throws {
        try validate()
        try Ledger.save(context) {
            var oldAccounts = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<WalletAccount>()).map { ($0.id, $0) })
            var wallets: [UUID: WalletAccount] = [:]
            for row in accounts {
                let item = oldAccounts.removeValue(forKey: row.id) ?? WalletAccount(name: row.name, kind: AccountKind(rawValue: row.type) ?? .bank)
                row.apply(item)
                if item.modelContext == nil { context.insert(item) }
                wallets[row.id] = item
            }
            var oldCategories = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<SpendingCategory>()).map { ($0.key, $0) })
            for row in categories {
                let item = oldCategories.removeValue(forKey: row.key) ?? SpendingCategory(row.name, key: row.key)
                row.apply(item)
                if item.modelContext == nil { context.insert(item) }
            }
            var oldGroups = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<SplitGroup>()).map { ($0.id, $0) })
            for row in groups {
                let item = oldGroups.removeValue(forKey: row.id) ?? SplitGroup(name: row.name, others: Array(row.members.dropFirst()))
                row.apply(item)
                if item.modelContext == nil { context.insert(item) }
            }
            var oldRules = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<PayeeRule>()).map { ($0.address, $0) })
            for row in rules {
                let item = oldRules.removeValue(forKey: row.address) ?? PayeeRule(address: row.address, category: row.category, own: row.own)
                row.apply(item)
                if item.modelContext == nil { context.insert(item) }
            }
            var oldPayments = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<Payment>()).map { ($0.id, $0) })
            for row in payments {
                let item = oldPayments.removeValue(forKey: row.id) ?? Payment(row.name, row.amount)
                row.apply(item, wallets: wallets)
                if item.modelContext == nil { context.insert(item) }
            }
            var oldRecords = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<WalletRecord>()).map { ($0.id, $0) })
            for row in records {
                let item = oldRecords.removeValue(forKey: row.id) ?? WalletRecord(row.kind, row.title)
                row.apply(item)
                if item.modelContext == nil { context.insert(item) }
            }
            for item in oldRecords.values { context.delete(item) }
            for item in oldPayments.values { context.delete(item) }
            for item in oldRules.values { context.delete(item) }
            for item in oldGroups.values { context.delete(item) }
            for item in oldCategories.values { context.delete(item) }
            for item in oldAccounts.values { context.delete(item) }
        }
    }

    struct WalletAccountData: Codable {
        let id: UUID
        let name: String
        let type: String
        let issuer: String
        let lastFour: String
        let archived: Bool

        init(_ item: WalletAccount) {
            id = item.id
            name = item.name
            type = item.type
            issuer = item.issuer
            lastFour = item.lastFour
            archived = item.archived
        }

        @MainActor func apply(_ item: WalletAccount) {
            item.id = id
            item.name = name
            item.type = type
            item.issuer = issuer
            item.lastFour = lastFour
            item.archived = archived
        }
    }

    struct SpendingCategoryData: Codable {
        let key: String
        let name: String
        let parentKey: String?
        let icon: String
        let colorName: String
        let archived: Bool

        init(_ item: SpendingCategory) {
            key = item.key
            name = item.name
            parentKey = item.parentKey
            icon = item.icon
            colorName = item.colorName
            archived = item.archived
        }

        @MainActor func apply(_ item: SpendingCategory) {
            item.key = key
            item.name = name
            item.parentKey = parentKey
            item.icon = icon
            item.colorName = colorName
            item.archived = archived
        }
    }

    struct SplitGroupData: Codable {
        let id: UUID
        let name: String
        let members: [String]
        let inactive: [Int]?
        let shareName: String?
        let directPayments: Bool
        let archived: Bool

        init(_ item: SplitGroup) {
            id = item.id
            name = item.name
            members = item.members
            inactive = item.inactive
            shareName = item.shareName
            directPayments = item.directPayments
            archived = item.archived
        }

        @MainActor func apply(_ item: SplitGroup) {
            item.id = id
            item.name = name
            item.members = members
            item.inactive = inactive
            item.shareName = shareName
            item.directPayments = directPayments
            item.archived = archived
        }
    }

    struct PayeeRuleData: Codable {
        let address: String
        let category: String
        let own: Bool
        let ownerAccountID: UUID?

        init(_ item: PayeeRule) {
            address = item.address
            category = item.category
            own = item.own
            ownerAccountID = item.ownerAccountID
        }

        @MainActor func apply(_ item: PayeeRule) {
            item.address = address
            item.category = category
            item.own = own
            item.ownerAccountID = ownerAccountID
        }
    }

    struct PaymentData: Codable {
        let id: UUID
        let date: Date
        let recordedAt: Date?
        let name: String
        let amount: Paise
        let category: String
        let type: String
        let method: String
        let wallet: String
        let accountID: UUID?
        let payeeID: String
        let reference: String
        let source: String
        let possibleDuplicate: Bool
        let groupID: UUID?
        let payer: Int
        let shares: [Paise]
        let contributions: [Paise]?
        let splitRecipe: Data?
        let groupNote: String?
        let receiver: Int?
        let originalID: UUID?
        let originalReference: String
        let orderID: String
        let alertType: String?
        let previousType: String?
        let peerID: UUID?
        let mergedIntoID: UUID?
        let skipMatching: Bool
        let reviewedCredit: Bool
        let notes: String?
        let tags: [String]?
        let categoryData: Data?
        let expectedRefund: Paise?
        let expectedSince: Date?
        let importedAmount: Paise?
        let cardCounterpart: String?
        let corrections: [String]?

        init(_ item: Payment) {
            id = item.id
            date = item.date
            recordedAt = item.recordedAt
            name = item.name
            amount = item.amount
            category = item.category
            type = item.type
            method = item.method
            wallet = item.wallet
            accountID = item.account?.id
            payeeID = item.payeeID
            reference = item.reference
            source = item.source
            possibleDuplicate = item.possibleDuplicate
            groupID = item.groupID
            payer = item.payer
            shares = item.shares
            contributions = item.contributions
            splitRecipe = item.splitRecipe
            groupNote = item.groupNote
            receiver = item.receiver
            originalID = item.originalID
            originalReference = item.originalReference
            orderID = item.orderID
            alertType = item.alertType
            previousType = item.previousType
            peerID = item.peerID
            mergedIntoID = item.mergedIntoID
            skipMatching = item.skipMatching
            reviewedCredit = item.reviewedCredit
            notes = item.notes
            tags = item.tags
            categoryData = item.categoryData
            expectedRefund = item.expectedRefund
            expectedSince = item.expectedSince
            importedAmount = item.importedAmount
            cardCounterpart = item.cardCounterpart
            corrections = item.corrections
        }

        @MainActor func apply(_ item: Payment, wallets: [UUID: WalletAccount]) {
            item.id = id
            item.date = date
            item.recordedAt = recordedAt
            item.name = name
            item.amount = amount
            item.category = category
            item.type = type
            item.method = method
            item.wallet = wallet
            item.account = accountID.flatMap { wallets[$0] }
            item.payeeID = payeeID
            item.reference = reference
            item.source = source
            item.possibleDuplicate = possibleDuplicate
            item.groupID = groupID
            item.payer = payer
            item.shares = shares
            item.contributions = contributions
            item.splitRecipe = splitRecipe
            item.groupNote = groupNote
            item.receiver = receiver
            item.originalID = originalID
            item.originalReference = originalReference
            item.orderID = orderID
            item.alertType = alertType
            item.previousType = previousType
            item.peerID = peerID
            item.mergedIntoID = mergedIntoID
            item.skipMatching = skipMatching
            item.reviewedCredit = reviewedCredit
            item.notes = notes
            item.tags = tags
            item.categoryData = categoryData
            item.expectedRefund = expectedRefund
            item.expectedSince = expectedSince
            item.importedAmount = importedAmount
            item.cardCounterpart = cardCounterpart
            item.corrections = corrections
        }
    }

    struct WalletRecordData: Codable {
        let id: UUID
        let kind: String
        let title: String
        let date: Date
        let owner: UUID?
        let paymentID: UUID?
        let value: Paise?
        let data: Data?
        let resolved: Bool
        let fingerprint: String?

        init(_ item: WalletRecord) {
            id = item.id
            kind = item.kind
            title = item.title
            date = item.date
            owner = item.owner
            paymentID = item.paymentID
            value = item.value
            data = item.data
            resolved = item.resolved
            fingerprint = item.fingerprint
        }

        @MainActor func apply(_ item: WalletRecord) {
            item.id = id
            item.kind = kind
            item.title = title
            item.date = date
            item.owner = owner
            item.paymentID = paymentID
            item.value = value
            item.data = data
            item.resolved = resolved
            item.fingerprint = fingerprint
        }
    }

    func validate() throws {
        let invalid = GroupError("This backup is incomplete or incompatible. Your wallet was not changed.")
        guard version == 1, Set(payments.map(\.id)).count == payments.count,
              Set(accounts.map(\.id)).count == accounts.count, Set(groups.map(\.id)).count == groups.count,
              Set(records.map(\.id)).count == records.count, Set(categories.map(\.key)).count == categories.count,
              Set(rules.map(\.address)).count == rules.count, !categories.isEmpty,
              payments.count <= 1000000, accounts.allSatisfy({ $0.lastFour.isEmpty || $0.lastFour.matches(#"^\d{4}$"#) }), groups.allSatisfy({ $0.members.count >= 2 && $0.members.count <= 1000 && $0.members.first == "You" })
        else { throw invalid }
        let groupSizes = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0.members.count) })
        let ids = Set(payments.map(\.id))
        let wallets = Set(accounts.map(\.id))
        var returned: [UUID: Paise] = [:]
        for row in payments {
            guard (1...999999999999).contains(row.amount), Kind(rawValue: row.type) != nil,
                  row.accountID.map(wallets.contains) ?? true,
                  [row.mergedIntoID,row.peerID,row.originalID].compactMap({ $0 }).allSatisfy(ids.contains),
                  row.mergedIntoID == nil || row.possibleDuplicate,
                  (row.expectedRefund ?? 0) <= row.amount else { throw invalid }
            if let parent = row.originalID { returned[parent, default: 0] += row.amount }
            if let group = row.groupID {
                guard let size = groupSizes[group], (0..<size).contains(row.payer),
                      row.shares.count <= size, row.shares.allSatisfy({ (0...row.amount).contains($0) }),
                      row.shares.reduce(0,+) <= row.amount else { throw invalid }
                if row.type == Kind.settlement.rawValue {
                    guard let receiver = row.receiver, (0..<size).contains(receiver), receiver != row.payer else { throw invalid }
                } else if row.receiver != nil { throw invalid }
                if let paid = row.contributions {
                    guard paid.count == row.shares.count, paid.allSatisfy({ (0...row.amount).contains($0) }),
                          paid.reduce(0,+) == row.amount, row.shares.reduce(0,+) == row.amount else { throw invalid }
                }
                if let data = row.splitRecipe {
                    let recipe = try JSONDecoder().decode(BillRecipe.self, from: data)
                    guard recipe.inputs.count <= size, recipe.lines.allSatisfy({ line in
                        line.participants.allSatisfy { (0..<size).contains($0) }
                    }) else { throw invalid }
                }
            } else if row.payer != 0 || !row.shares.isEmpty || row.receiver != nil || row.contributions != nil { throw invalid }
            if let data = row.categoryData {
                let parts = try JSONDecoder().decode([CategoryPart].self, from: data)
                guard parts.count <= 10000, parts.allSatisfy({ (1...row.amount).contains($0.amount) }),
                      parts.reduce(0, { $0 + $1.amount }) == row.amount else { throw invalid }
            }
        }
        for row in payments where returned[row.id, default: 0] > (row.contributions?.first ?? row.amount) { throw invalid }
        for record in records {
            if record.kind == "plan" {
                guard let data = record.data, let plan = try? JSONDecoder().decode(MonthlyPlan.self, from: data),
                      (1...31).contains(plan.day), (0..<(record.owner.flatMap { groupSizes[$0] } ?? 1)).contains(plan.payer),
                      (1...999999999999).contains(record.value ?? 0) else { throw invalid }
            }
            if record.kind == "closed" {
                guard let data = record.data, let saved = try? JSONDecoder().decode(ClosedMonth.self, from: data),
                      saved.balances.allSatisfy({ (-1000000000000000000...1000000000000000000).contains($0) }) else { throw invalid }
            }
        }
    }

    static func csv(_ payments: [Payment], catalog: CategoryCatalog) -> String {
        func escape(_ text: String) -> String {
            let safe = "=+-@".contains(text.clean.first ?? " ") ? "'" + text : text
            return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let book = ReturnBook(payments)
        var rows = ["Date IST,Payee,Type,Amount INR,My spending INR,Funded INR,Categories,Method,Wallet,Source,Status,Tags,Notes"]
        for item in payments where item.mergedIntoID == nil {
            let categories = item.portions(item.amount).map { "\(catalog.path($0.key)) \($0.value.entry)" }.sorted().joined(separator: " | ")
            var fields = [SpendingReport.label(item.date, format: "yyyy-MM-dd HH:mm:ss"), item.name, item.type,
                          item.amount.entry, book.cost(item).entry, item.funded.entry, item.kind == .purchase ? categories : ""]
            fields += [item.method, item.walletLabel, item.source, item.label, (item.tags ?? []).joined(separator: " "), item.notes ?? ""]
            rows.append(fields.map(escape).joined(separator: ","))
        }
        return rows.joined(separator: "\r\n")
    }
}
