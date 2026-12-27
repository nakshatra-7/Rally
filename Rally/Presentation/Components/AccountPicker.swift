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
