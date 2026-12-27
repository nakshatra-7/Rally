import SwiftUI
import SwiftData

struct EntryView: View {
    var resolving: WalletRecord? = nil
    var plan: WalletRecord? = nil
    var period: Date? = nil
    @State private var prefilled = false
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var close
    @State private var name = ""
    @State private var amount = ""
    @State private var date = Date.now
    @State private var category = Category.unknown
    @State private var method = "UPI"
    @State private var wallet = ""
    @State private var account: WalletAccount?
    @State private var address = ""
    @State private var kind = Kind.purchase
    @State private var issue: String?
    @Query private var rules: [PayeeRule]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Amount in ₹", text: $amount).keyboardType(.decimalPad)
                        .font(.title2.monospacedDigit())
                    TextField("Merchant or payee", text: $name)
                    DatePicker("Date", selection: $date, in: ...Date.now)
                    Picker("Type", selection: $kind) {
                        ForEach(Kind.allCases.filter { $0 != .settlement }, id: \.self) { Text($0.rawValue) }
                    }
                    if kind == .purchase { CategoryPicker(category: $category) }
                }
                Section("Payment details") {
                    Picker("Method", selection: $method) {
                        ForEach(["UPI", "Card", "Bank", "Cash"], id: \.self) { Text($0) }
                    }
                    if method == "UPI" && (kind == .purchase || kind == .transfer) {
                        TextField("Destination UPI ID (optional)", text: $address).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    AccountPicker(method: method, selection: $account)
                    if account == nil && method != "Cash" {
                        TextField("Source nickname or last 4 digits", text: $wallet)
                        if wallet.matches(#"(?:[0-9][ -]?){5,}"#) {
                            Text("Use only the last four digits.").font(.caption).foregroundStyle(.red)
                        }
                    }
                }
            }
            .onChange(of: method) { _, new in
                if account?.kind.supports(new) != true { account = nil }
                wallet = ""
            }
            .onAppear {
                if !prefilled, let plan, let period {
                    prefilled = true
                    name = plan.title
                    amount = plan.value?.entry ?? ""
                    category = plan.plan?.category ?? Category.unknown
                    date = min(.now, plan.due(period))
                }
            }
            .navigationTitle("Add payment").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { close() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(name.clean.isEmpty || Paise.parse(amount) == nil ||
                        (account == nil && method != "Cash" && wallet.matches(#"(?:[0-9][ -]?){5,}"#)) ||
                        (method == "UPI" && !address.clean.isEmpty && !address.clean.matches(#"^[a-z0-9._-]+@[a-z0-9_-]+$"#)))
                }
            }.issue($issue)
        }
    }

    private func save() {
        guard let value = Paise.parse(amount) else { return }
        let id = method == "UPI" && (kind == .purchase || kind == .transfer) ? address.clean.lowercased() : ""
        let item = Payment(name.clean, value, date: date, kind: kind, category: category, method: method,
                           wallet: method == "Cash" ? "" : account?.displayName ?? wallet.clean, payeeID: id)
        do {
            let accounts = try context.fetch(FetchDescriptor<WalletAccount>())
            try Ledger.save(context) {
                if kind == .purchase && rules.contains(where: { $0.address == id && $0.own }) {
                    item.kind = .transfer
                } else if kind == .purchase && category == Category.unknown {
                    try Ledger.classify(item, in: context)
                } else { try Ledger.remember(item, in: context) }
                context.insert(item)
                if let plan, let period { try plan.resolve(period, with: item, context: context) }
                resolving?.resolved = true
                resolving?.paymentID = item.id
                item.account = account ?? WalletAccount.match(item, in: accounts)
            }
            WalletNotifications.refresh(context)
            close()
        } catch { issue = error.localizedDescription }
    }
}
