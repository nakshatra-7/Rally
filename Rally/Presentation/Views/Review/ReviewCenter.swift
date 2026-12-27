import SwiftUI
import SwiftData

struct ReviewCenter: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \WalletRecord.date, order: .reverse) private var events: [WalletRecord]
    @Query(sort: \Payment.date, order: .reverse) private var payments: [Payment]
    @State private var issue: String?
    @State private var recovering: WalletRecord?
    @State private var batch = false
    @State private var importing = false

    var body: some View {
        let book = ReturnBook(payments)
        let pending = payments.filter(book.needsReview)
        let failed = events.filter { $0.kind == "unparsed" && !$0.resolved }
        List {
            Section {
                ForEach(["SMS","Email","Shortcuts","Pasted alert"], id: \.self) { source in
                    let last = events.first { $0.kind == "capture" && $0.title == source }
                    LabeledContent(source, value: last?.date.formatted() ?? "No imports")
                }
                Button("Setup and test import", systemImage: "bolt") { importing = true }
                NavigationLink("Check against a statement") { ReconciliationView() }
            } header: { Text("Last successful import") } footer: {
                Text("A missing alert leaves no trace. Compare your wallet with the bank statement to find missing purchases.")
            }
            if !failed.isEmpty {
                Section {
                    ForEach(failed) { event in
                        VStack(alignment: .leading, spacing: 8) {
                            Text("\(event.title) · \(event.date.formatted())")
                            HStack {
                                Button("Add payment") { recovering = event }
                                Spacer()
                                Button("Dismiss") {
                                    do { try Ledger.save(context) { event.resolved = true } }
                                    catch { issue = error.localizedDescription }
                                }
                            }.buttonStyle(.borderless)
                        }
                    }
                } header: { Text("Unconfirmed alerts · \(failed.count)") } footer: {
                    Text("Check the original message before adding an entry. Unconfirmed or failed payments never increase spending. Message bodies are discarded.")
                }
            }
            Section {
                let counted = pending.reduce(Paise(0)) { $0 + book.cost($1) }
                LabeledContent("Included in my spending", value: counted.money)
                LabeledContent("Held duplicates", value: pending.filter(\.possibleDuplicate).reduce(Paise(0)) { $0 + $1.amount }.money)
                LabeledContent("Unknown debits", value: pending.filter { $0.kind == .unclear && !$0.possibleDuplicate }.reduce(Paise(0)) { $0 + $1.amount }.money)
                if !pending.isEmpty { Button("Batch edit") { batch = true } }
                ForEach(pending) { PaymentLink(item: $0) }
            } header: { Text("Needs review · \(pending.count)") }
            Section("Recent successful alerts") {
                ForEach(events.filter { $0.kind == "capture" }.prefix(25)) { event in
                    LabeledContent("\(event.title) · \(event.date.formatted())", value: event.value?.money ?? "")
                        .font(.caption)
                }
            }
        }.navigationTitle("Review & reconcile").navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $batch) { BatchReview(items: pending) }
            .sheet(isPresented: $importing) { CaptureView() }
            .sheet(item: $recovering) { EntryView(resolving: $0) }
            .issue($issue)
    }
}

struct ReconciliationView: View {
    @Environment(\.modelContext) private var context
    @Query private var accounts: [WalletAccount]
    @Query(sort: \Payment.date, order: .reverse) private var payments: [Payment]
    @Query(sort: \WalletRecord.date, order: .reverse) private var events: [WalletRecord]
    @State private var date = Date.now
    @State private var id: UUID?
    @State private var total = ""
    @State private var count = ""
    @State private var issue: String?
    @State private var adding = false
    var body: some View {
        let report = Month(date, payments)
        let purchases = report.purchases.filter { $0.funded > 0 && (id == nil || $0.account?.id == id) }
        let gross = purchases.reduce(Paise(0)) { $0 + $1.funded }
        let actual = total == "0" ? Paise(0) : Paise.parse(total)
        let period = SpendingReport.start(of: date)
        let failures = events.filter { $0.kind == "unparsed" && !$0.resolved && SpendingReport.start(of: $0.date) == period }
        List {
            MonthNavigation(date: $date, payments: payments)
            Section {
                Picker("Wallet", selection: $id) {
                    Text("All wallets").tag(UUID?.none)
                    ForEach(accounts) { Text($0.displayName).tag(Optional($0.id)) }
                }
                LabeledContent("Recorded purchases · \(purchases.count)", value: gross.money)
                TextField("Statement purchases in ₹", text: $total).keyboardType(.decimalPad)
                TextField("Purchase count", text: $count).keyboardType(.numberPad)
                if let actual, let n = Int(count), n >= 0 {
                    LabeledContent("Statement minus wallet", value: (actual - gross).money)
                    LabeledContent("Count difference", value: "\(n - purchases.count)")
                    Button("Save check") {
                        do {
                            let record = WalletRecord("check", "\(n)", date: period, owner: id, value: actual)
                            try Ledger.save(context) {
                                for old in events where old.kind == "check" && old.date == period && old.owner == id { context.delete(old) }
                                context.insert(record)
                            }
                        } catch { issue = error.localizedDescription }
                    }
                }
                if let saved = events.first(where: { $0.kind == "check" && $0.date == period && $0.owner == id }) {
                    LabeledContent("Saved statement · \(saved.title)", value: saved.value?.money ?? "")
                    Text(saved.value == gross && Int(saved.title) == purchases.count ? "Count and amount agree. Check individual entries too." : "Totals differ. Check for missing or duplicate entries.")
                        .font(.caption)
                }
                LabeledContent("Unconfirmed alerts across wallets", value: "\(failures.count)")
                Button("Add missing payment", systemImage: "plus") { adding = true }
            } footer: { Text("Compare gross purchases in the calendar month, before credits. Exclude transfers, repayments and card bills.") }
            Section("Purchases") {
                ForEach(purchases) { payment in
                    PaymentLink(item: payment)
                    if payment.funded != payment.amount { LabeledContent("You funded", value: payment.funded.money) }
                }
            }
        }
        .onChange(of: date) { total = ""; count = "" }
        .onChange(of: id) { total = ""; count = "" }
        .sheet(isPresented: $adding) { EntryView() }
        .navigationTitle("Statement check").navigationBarTitleDisplayMode(.inline).issue($issue)
    }
}

struct OutstandingView: View {
    @Query private var groups: [SplitGroup]
    @Query(sort: \Payment.date) private var payments: [Payment]
    private func age(_ date: Date) -> String {
        let calendar = Month.calendar
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: .now)).day ?? 0
        return days == 0 ? "Today" : "\(days) days ago"
    }
    var body: some View {
        let book = ReturnBook(payments)
        let waiting = payments.filter { !$0.possibleDuplicate && $0.kind == .purchase && ($0.expectedRefund ?? 0) > book.returned($0) }
        List {
            Section {
                LabeledContent("Still expected", value: waiting.reduce(Paise(0)) { $0 + ($1.expectedRefund ?? 0) - book.returned($1) }.money)
                ForEach(waiting) { item in
                    NavigationLink { PaymentDetail(item: item) } label: {
                        VStack(alignment: .leading) {
                            LabeledContent(item.name, value: ((item.expectedRefund ?? 0) - book.returned(item)).money)
                            Text("Tracked since \(age(item.expectedSince ?? item.date))").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: { Text("Expected refunds") } footer: {
                Text("Use Edit payment to track a promised return. Actual credits reduce the amount due.")
            }
            ForEach(groups) { group in
                let ledger = GroupLedger(group, payments: payments)
                let mine = ledger.plan.filter { $0.from == 0 || $0.to == 0 }
                if !mine.isEmpty {
                    Section {
                        ForEach(mine) { step in
                            LabeledContent("\(group.members[step.from]) → \(group.members[step.to])", value: step.amount.money)
                        }
                        let balances = ledger.members[0]
                        let outstanding = abs(balances.closing)
                        let sign: Paise = balances.closing >= 0 ? 1 : -1
                        let history = ledger.entries.filter { $0.kind == .purchase }
                        let open = unrecovered(history, book: book, outstanding: outstanding, sign: sign)
                        ForEach(open, id: \.payment.id) { line in
                            NavigationLink { PaymentDetail(item: line.payment) } label: {
                                LabeledContent("\(line.payment.name) · \(age(line.payment.date))", value: line.amount.money).font(.caption)
                            }
                        }
                        NavigationLink("Manage settlement") { GroupDetail(group: group) }
                    } header: { Text(group.name) } footer: {
                        Text("Bill ages estimate your net balance by clearing oldest amounts first. The actual settlement may involve different people.")
                    }
                }
            }
        }.navigationTitle("Balances & refunds").navigationBarTitleDisplayMode(.inline)
    }

    private struct OpenBill { let payment: Payment; let amount: Paise }
    private func unrecovered(_ bills: [Payment], book: ReturnBook, outstanding: Paise, sign: Paise) -> [OpenBill] {
        var remaining = outstanding
        var result: [OpenBill] = []
        for item in bills where remaining > 0 {
            let shares = book.shares(item)
            let value = ((book.funding(item, shares: shares).first ?? 0) - (shares.first ?? 0)) * sign
            if value > 0 {
                let portion = min(remaining, value)
                result.append(OpenBill(payment: item, amount: portion))
                remaining -= portion
            }
        }
        return result.reversed()
    }
}
