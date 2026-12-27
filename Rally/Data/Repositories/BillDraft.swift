import Foundation
import SwiftData

struct BillDraft {
    let group: SplitGroup
    let payment: Payment?
    var name: String
    var amount: String
    var date: Date
    var category: String
    var payer: Int
    var account: WalletAccount?
    var recipe: BillRecipe
    var contributions: [String]

    init(group: SplitGroup, payment: Payment? = nil) {
        self.group = group
        self.payment = payment
        let editing = payment?.groupID != nil
        name = payment?.name ?? ""
        amount = editing ? payment?.shared.entry ?? "" : payment?.amount.entry ?? ""
        date = payment?.date ?? .now
        category = payment?.category ?? Category.unknown
        payer = payment?.contributions == nil ? payment?.payer ?? 0 : -1
        account = payment?.account
        let paid = payment?.contributions ?? []
        contributions = group.members.indices.map { paid.indices.contains($0) ? paid[$0].entry : "" }
        if let data = payment?.splitRecipe, var saved = try? JSONDecoder().decode(BillRecipe.self, from: data),
           saved.inputs.count <= group.members.count {
            saved.inputs += Array(repeating: "", count: group.members.count - saved.inputs.count)
            recipe = saved
        } else if let payment, editing {
            recipe = BillRecipe(mode: .exact, inputs: group.members.indices.map {
                payment.shares.indices.contains($0) ? payment.shares[$0].entry : ""
            })
        } else {
            recipe = BillRecipe(inputs: group.members.indices.map { group.isActive($0) ? "1" : "0" })
        }
    }

    var manual: Bool { payment == nil || payment?.method == "Group" }
    var eligible: [Int] {
        group.members.indices.filter { index in
            if group.isActive(index) { return true }
            guard let payment, payment.groupID != nil else { return false }
            if payment.payer == index || (payment.shares.indices.contains(index) && payment.shares[index] > 0) { return true }
            if let paid = payment.contributions, paid.indices.contains(index) { return paid[index] > 0 }
            return false
        }
    }
    var total: Paise? { Paise.parse(amount) }
    var shares: [Paise]? { total.flatMap(recipe.split) }
    var paid: [Paise]? {
        guard let total else { return nil }
        if payer == -1 {
            guard manual, let amounts = BillRecipe.parseAmounts(contributions),
                  amounts.count == group.members.count, amounts.filter({ $0 > 0 }).count >= 2,
                  amounts.reduce(0, +) == total else { return nil }
            return amounts
        }
        guard eligible.contains(payer), manual || payer == 0 else { return nil }
        return group.members.indices.map { $0 == payer ? total : 0 }
    }

    mutating func choose(_ mode: AllocationMode) {
        recipe.mode = mode
        let participants = eligible
        let on = mode == .equal || mode == .weights
        recipe.inputs = group.members.indices.map { on && participants.contains($0) ? "1" : "" }
        if mode == .items && recipe.lines.isEmpty { recipe.lines = [BillLine(participants: participants)] }
    }

    var warning: String? {
        guard let total else { return "Enter a shared amount." }
        if !manual, let payment, total > payment.amount { return "The shared amount exceeds this payment." }
        if name.clean.isEmpty { return "Enter a bill name." }
        guard paid != nil else {
            if let entered = BillRecipe.parseAmounts(contributions) {
                let left = total - entered.reduce(0, +)
                if left != 0 { return "Contributions are \(abs(left).money) \(left > 0 ? "short" : "over")." }
            }
            return "Enter contributions from at least two people."
        }
        guard shares != nil else {
            switch recipe.mode {
            case .equal: return "Choose at least one participant."
            case .weights: return "Use whole weights from 0 to 10,000. Give at least one person a share."
            case .items: return "Name each item, select its participants and match the bill total."
            case .exact, .percent:
                guard let values = BillRecipe.parseAmounts(recipe.inputs) else { return "Use up to two decimal places." }
                let left = (recipe.mode == .percent ? 10000 : total) - values.reduce(0, +)
                let label = recipe.mode == .percent ? abs(left).entry + "%" : abs(left).money
                return left > 0 ? "\(label) still to allocate." : "\(label) over the total."
            }
        }
        return nil
    }

    @MainActor func save(in context: ModelContext, plan: WalletRecord? = nil, period: Date? = nil) throws {
        guard warning == nil, let shares, let paid, let total, let first = paid.firstIndex(where: { $0 > 0 }),
              shares.count == group.members.count, !group.archived else {
            throw GroupError(warning ?? "The group changed. Reopen the bill.")
        }
        let bill = payment ?? Payment(name.clean, total, date: date, category: category, method: "Group")
        guard bill.kind == .purchase, !bill.possibleDuplicate, bill.peerID == nil,
              bill.groupID == nil || bill.groupID == group.id else { throw GroupError("This purchase is already assigned.") }
        if manual && bill.categoryData != nil && total != bill.amount {
            throw GroupError("Remove the category allocation before changing this bill total.")
        }
        let book = ReturnBook(try context.fetch(FetchDescriptor<Payment>()))
        if book.returned(bill) > 0 && manual &&
            (total != bill.amount || paid != originalFunding(bill)) {
            throw GroupError("Unlink the return before changing the total or who paid.")
        }
        try Ledger.save(context) {
            if payment == nil { context.insert(bill) }
            else { bill.correct("Group shares", bill.shares.map(\.money).joined(separator: ", "), shares.map(\.money).joined(separator: ", ")) }
            if manual {
                bill.name = name.clean
                bill.date = date
                bill.amount = total
                bill.category = category
                if category == Category.unknown && payment == nil { try Ledger.classify(bill, in: context) }
                bill.account = paid[0] > 0 ? account : nil
            }
            bill.payer = first
            bill.contributions = payer == -1 ? paid : nil
            bill.shares = shares
            bill.groupID = group.id
            bill.splitRecipe = try JSONEncoder().encode(recipe)
            if let plan, let period, plan.plan?.recurring == true {
                try plan.resolve(period, with: bill, context: context)
            }
        }
    }

    private func originalFunding(_ bill: Payment) -> [Paise] {
        let original = bill.contributions ?? group.members.indices.map { $0 == bill.payer ? bill.shared : 0 }
        return group.members.indices.map { original.indices.contains($0) ? original[$0] : 0 }
    }
}
