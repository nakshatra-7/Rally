import SwiftUI
import SwiftData

struct RepayView: View {
    let group: SplitGroup
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var close
    @Query(sort: \Payment.date, order: .reverse) private var payments: [Payment]
    @State private var from: Int
    @State private var to: Int
    @State private var amount: String
    @State private var date = Date.now
    @State private var note = ""
    @State private var issue: String?
    @State private var candidate: Payment?

    init(group: SplitGroup, transfer: Transfer) {
        self.group = group
        _from = State(initialValue: transfer.from)
        _to = State(initialValue: transfer.to)
        _amount = State(initialValue: transfer.amount.entry)
    }

    var body: some View {
        let ledger = GroupLedger(group, payments: payments)
        let limit = ledger.limit(from: from, to: to)
        let value = Paise.parse(amount)
        NavigationStack {
            Form {
                Section {
                    if group.directPayments {
                        LabeledContent("From", value: group.members[from])
                        LabeledContent("To", value: group.members[to])
                    } else {
                        Picker("From", selection: $from) {
                            ForEach(ledger.members.indices.filter { ledger.members[$0].closing < 0 }, id: \.self) { i in
                                Text(group.members[i]).tag(i)
                            }
                        }
                        Picker("To", selection: $to) {
                            ForEach(ledger.members.indices.filter { ledger.members[$0].closing > 0 }, id: \.self) { i in
                                Text(group.members[i]).tag(i)
                            }
                        }
                    }
                    LabeledContent("Maximum", value: limit.money)
                    TextField("Amount in ₹", text: $amount).keyboardType(.decimalPad).font(.title2.monospacedDigit())
                    if let value, value <= limit {
                        LabeledContent("Remaining for this pair", value: (limit - value).money)
                    }
                } header: { Text(group.name) } footer: {
                    Text("Record only money already paid. Partial repayments leave the rest outstanding.")
                }
                DisclosureGroup("Why this payment?") {
                    ForEach(ledger.explanation(from: from, to: to), id: \.self) { line in
                        Text(line).font(.subheadline)
                    }
                }
                if let value, value <= limit {
                    existing(value, book: ledger.returns)
                }
                Section {
                    DatePicker("Paid on", selection: $date, in: ...Date.now)
                    TextField("Private note (optional)", text: $note, axis: .vertical)
                    Button("Record manual repayment") {
                        guard let value else { return }
                        do {
                            try group.record(Transfer(from: from, to: to, amount: value), on: date, note: note, in: context)
                            close()
                        } catch { issue = error.localizedDescription }
                    }.disabled(value == nil || (value ?? 0) > limit)
                } header: { Text("Manual entry") } footer: {
                    Text("If this repayment is already in your wallet, link that entry instead. You can undo repayments from the group history.")
                }
            }.navigationTitle("Record repayment").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Cancel") { close() } }
                .onChange(of: from) { amount = ledger.limit(from: from, to: to).entry }
                .onChange(of: to) { amount = ledger.limit(from: from, to: to).entry }
                .confirmationDialog("Link this wallet payment?", isPresented: Binding(
                    get: { candidate != nil }, set: { if !$0 { candidate = nil } }
                ), presenting: candidate) { payment in
                    Button("Link \(payment.amount.money) to \(group.name)") { link(payment) }
                } message: { payment in
                    Text("\(payment.name) · \(payment.date.formatted())\n\(group.members[from]) → \(group.members[to])")
                }.issue($issue)
        }
    }

    @ViewBuilder private func existing(_ value: Paise, book: ReturnBook) -> some View {
        if from == 0 || to == 0 {
            let matches = payments.filter {
                $0.freeToMatch && $0.amount == value && $0.method != "Group" && $0.method != "Card" &&
                book.returned($0) == 0 && (to == 0 ? $0.kind == .credit : [.unclear, .purchase].contains($0.kind))
            }
            if !matches.isEmpty {
                Section {
                    ForEach(matches) { item in
                        Button { candidate = item } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                LabeledContent(item.name, value: item.amount.money)
                                Text("\(item.walletLabel) · \(item.date.formatted())").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: { Text("Link an existing payment") } footer: {
                    Text("Matched by direction and amount. Confirm the person and date before linking.")
                }
            }
        }
    }

    private func link(_ payment: Payment) {
        do {
            let items = try context.fetch(FetchDescriptor<Payment>())
            let options = Intelligence.repayments(payment, groups: [group], items: items)
            guard let option = options.first(where: { $0.from == from && $0.to == to }) else {
                throw GroupError("The payment or balance changed. Check the group again.")
            }
            try Ledger.save(context) { try Intelligence.confirm(option, for: payment, in: items) }
            close()
        } catch { issue = error.localizedDescription }
    }
}
