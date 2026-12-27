import SwiftUI
import SwiftData

struct AccountPicker: View {
    let method: String
    @Binding var selection: WalletAccount?
    @Query(sort: \WalletAccount.name) private var accounts: [WalletAccount]
    @State private var creating = false

    var body: some View {
        Picker("Wallet", selection: $selection) {
            Text("Unassigned").tag(WalletAccount?.none)
            ForEach(accounts.filter { $0.id == selection?.id || (!$0.archived && $0.kind.supports(method)) }) { account in
                Text(account.displayName).tag(Optional(account))
            }
        }
        Button("New wallet", systemImage: "plus.circle") { creating = true }
            .sheet(isPresented: $creating) {
                AccountEditor(method: method) { selection = $0 }
            }
    }
}

struct AccountsView: View {
    @Query(sort: \WalletAccount.name) private var accounts: [WalletAccount]
    @Query(sort: \Payment.date, order: .reverse) private var payments: [Payment]
    @Query private var rules: [PayeeRule]
    @State private var creating = false

    var body: some View {
        let active = accounts.filter { !$0.archived }
        let archived = accounts.filter(\.archived)
        let unassigned = payments.filter { $0.canAssignWallet && $0.account == nil }
        List {
            if active.isEmpty {
                Section {
                    ContentUnavailableView("Add your first wallet", systemImage: "wallet.bifold",
                        description: Text("Track purchases and refunds by card, bank account or cash."))
                }.listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(active) { account in
                        NavigationLink { AccountDetail(account: account) } label: {
                            AccountRow(account: account, payments: payments)
                        }
                    }
                } header: { Text("Purchases this month") }
            }
            Button("Add wallet", systemImage: "plus.circle") { creating = true }
            if !unassigned.isEmpty {
                Section {
                    NavigationLink {
                        List(unassigned) { PaymentLink(item: $0) }.navigationTitle("Unassigned")
                    } label: {
                        LabeledContent("Unassigned payments", value: "\(unassigned.count)")
                    }
                } footer: { Text("Open a payment to assign it, or review matching payments inside a wallet.") }
            }
            let personal = rules.filter { $0.own && $0.ownerAccountID == nil }.sorted { $0.address < $1.address }
            if !personal.isEmpty {
                Section("My other UPI IDs") {
                    ForEach(personal) { rule in PersonalIDRow(rule: rule) }
                }
            }
            if !archived.isEmpty {
                Section("Archived") {
                    ForEach(archived) { account in
                        NavigationLink(account.displayName) { AccountDetail(account: account) }
                    }
                }
            }
        }
        .navigationTitle("Wallets")
        .sheet(isPresented: $creating) { AccountEditor() }
    }
}

private struct PersonalIDRow: View {
    @Environment(\.modelContext) private var context
    let rule: PayeeRule
    @State private var confirming = false
    @State private var issue: String?
    var body: some View {
        HStack {
            Text(rule.address)
            Spacer()
            Button("Remove", role: .destructive) { confirming = true }
        }.confirmationDialog("Stop treating payments to this ID as self-transfers?", isPresented: $confirming) {
            Button("Remove ID", role: .destructive) {
                do { try Ledger.save(context) { context.delete(rule) } }
                catch { issue = error.localizedDescription }
            }
        }.issue($issue)
    }
}

private struct AccountRow: View {
    let account: WalletAccount
    let payments: [Payment]
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: account.kind.symbol)
                .foregroundStyle(Color.jade)
                .frame(width: 40, height: 40)
                .background(Color.jade.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 4) {
                Text(account.displayName).font(.headline)
                Text([account.issuer, account.type].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(WalletMonth(account, date: .now, payments: payments).purchases.money)
                .font(.callout.weight(.semibold)).monospacedDigit()
        }.padding(.vertical, 5)
    }
}

struct AccountEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var close
    @Query private var accounts: [WalletAccount]
    @Query private var rules: [PayeeRule]
    @State private var draft: AccountDraft
    @State private var issue: String?
    private let account: WalletAccount?
    private let method: String
    private let saved: (WalletAccount) -> Void

    init(account: WalletAccount? = nil, rules: [PayeeRule] = [], method: String = "",
         saved: @escaping (WalletAccount) -> Void = { _ in }) {
        self.account = account
        self.method = method
        self.saved = saved
        var initial = AccountDraft(account, rules: rules)
        if account == nil {
            if method == "Cash" { initial.kind = .cash }
            if method == "Bank" || method == "UPI" { initial.kind = .bank }
        }
        _draft = State(initialValue: initial)
    }

    var body: some View {
        let warning = draft.validation(existing: account, accounts: accounts, rules: rules)
        NavigationStack {
            Form {
                Section {
                    TextField("Nickname", text: $draft.name)
                    Picker("Type", selection: $draft.kind) {
                        ForEach(AccountKind.allCases.filter { $0.supports(method) }, id: \.self) { kind in
                            Label(kind.rawValue, systemImage: kind.symbol).tag(kind)
                        }
                    }.disabled(account != nil)
                    if draft.kind != .cash {
                        TextField("Bank or issuer", text: $draft.issuer)
                        TextField("Last 4 digits (optional)", text: $draft.lastFour).keyboardType(.numberPad)
                    }
                } footer: {
                    if draft.kind != .cash {
                        Text("Only enter the last four digits. Incoming alerts use them to match a funding source when it’s clear.")
                    }
                }
                if draft.kind.supports("UPI") {
                    Section {
                        TextField("e.g. name@bank", text: $draft.addresses, axis: .vertical)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    } header: { Text("My UPI IDs") } footer: {
                        Text("Separate IDs you own with commas. Future payments to these exact IDs count as self-transfers. Removing an ID stops that rule.")
                    }
                }
                if let warning, !draft.name.clean.isEmpty {
                    Text(warning).font(.callout).foregroundStyle(.red)
                }
            }
            .navigationTitle(account == nil ? "New wallet" : "Edit wallet")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { close() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            let result = try draft.save(account, in: context)
                            saved(result)
                            close()
                        } catch { issue = error.localizedDescription }
                    }.disabled(warning != nil)
                }
            }.issue($issue)
        }
    }
}

private struct AccountDetail: View {
    let account: WalletAccount
    @Environment(\.modelContext) private var context
    @Query(sort: \Payment.date, order: .reverse) private var payments: [Payment]
    @Query private var accounts: [WalletAccount]
    @Query private var rules: [PayeeRule]
    @State private var date = Date.now
    @State private var editing = false
    @State private var issue: String?
    @State private var confirming = false

    private var suggestions: [Payment] {
        payments.filter { $0.account == nil && WalletAccount.match($0, in: accounts)?.id == account.id }
    }

    private var monthStart: Date { Month.calendar.dateInterval(of: .month, for: date)!.start }
    private func offset(_ n: Int) -> Date {
        Month.calendar.date(byAdding: .month, value: n, to: monthStart)!
    }

    var body: some View {
        let totals = WalletMonth(account, date: date, payments: payments)
        let ids = rules.filter { $0.ownerAccountID == account.id }.map(\.address).sorted()
        let matches = suggestions
        List {
            Section {
                HStack {
                    Button { date = offset(-1) } label: { Image(systemName: "chevron.left") }.accessibilityLabel("Previous month")
                    Spacer()
                    Text(Month(date, []).name).font(.headline)
                    Spacer()
                    Button { date = offset(1) } label: { Image(systemName: "chevron.right") }.accessibilityLabel("Next month")
                        .disabled(offset(1) > .now)
                }.buttonStyle(.borderless)
                VStack(alignment: .leading, spacing: 8) {
                    Label("Purchases", systemImage: account.kind.symbol).font(.subheadline)
                    Text(totals.purchases.money).font(.largeTitle.bold()).minimumScaleFactor(0.6).lineLimit(1)
                    Divider().overlay(.white.opacity(0.35))
                    LabeledContent("Refunds and reversals", value: totals.refunds.money)
                }.foregroundStyle(.white).padding(20)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(LinearGradient(colors: [.summaryStart, .summaryEnd], startPoint: .topLeading, endPoint: .bottomTrailing))
            } footer: { Text("Purchases include the full amount you paid for others. Refunds use the date the money came back.") }
            Section {
                LabeledContent("Type", value: account.type)
                if !account.issuer.isEmpty { LabeledContent("Issuer", value: account.issuer) }
                ForEach(ids, id: \.self) { LabeledContent("My UPI ID", value: $0) }
                if !matches.isEmpty {
                    NavigationLink("Review \(matches.count) matching payments") {
                        LinkPayments(account: account, items: matches)
                    }
                }
                NavigationLink("All activity") {
                    List(payments.filter { $0.mergedIntoID == nil && $0.account?.id == account.id }) { PaymentLink(item: $0) }.navigationTitle(account.name)
                }
            }
            Section("This period") {
                if totals.items.isEmpty { Text("No activity this month").foregroundStyle(.secondary) }
                ForEach(totals.items) { PaymentLink(item: $0) }
            }
            Section {
                Button(account.archived ? "Restore wallet" : "Archive wallet") { confirming = true }
            } footer: { Text("Archiving keeps history and personal UPI rules. Archived wallets are excluded from new payment matching.") }
        }
        .navigationTitle(account.displayName).navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Edit") { editing = true } }
        .sheet(isPresented: $editing) { AccountEditor(account: account, rules: rules) }
        .confirmationDialog(account.archived ? "Restore wallet?" : "Archive wallet?", isPresented: $confirming) {
            Button(account.archived ? "Restore" : "Archive") {
                do { try Ledger.save(context) { account.archived.toggle() } }
                catch { issue = error.localizedDescription }
            }
        }.issue($issue)
    }
}

private struct LinkPayments: View {
    let account: WalletAccount
    let items: [Payment]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var close
    @State private var selected: Set<UUID> = []
    @State private var issue: String?
    var body: some View {
        List {
            Section {
                ForEach(items) { item in
                    Button {
                        if !selected.insert(item.id).inserted { selected.remove(item.id) }
                    } label: {
                        HStack {
                            Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                            VStack(alignment: .leading) {
                                Text(item.name).foregroundStyle(.primary)
                                Text("\(item.walletLabel) · \(item.date.formatted(date: .abbreviated, time: .omitted))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(item.amount.money)
                        }
                    }
                }
            } footer: { Text("Choose the payments you recognize as belonging to \(account.displayName).") }
        }
        .navigationTitle("Review matches").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Link \(selected.count)") {
                do {
                    try Ledger.save(context) {
                        let payments = try context.fetch(FetchDescriptor<Payment>())
                        for item in items where selected.contains(item.id) && item.account == nil {
                            item.account = account
                            Intelligence.reconcile(item, in: payments)
                        }
                    }
                    close()
                } catch { issue = error.localizedDescription }
            }.disabled(selected.isEmpty)
        }.issue($issue)
    }
}
