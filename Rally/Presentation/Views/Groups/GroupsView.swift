import SwiftUI
import SwiftData

func balanceLabel(_ value: Paise) -> String {
    value == 0 ? "Even" : value > 0 ? "To receive \(value.money)" : "To pay \((-value).money)"
}

struct GroupsView: View {
    let groups: [SplitGroup]
    let payments: [Payment]
    @State private var creating = false

    var body: some View {
        List {
            if groups.isEmpty {
                ContentUnavailableView("Share a bill", systemImage: "person.3",
                    description: Text("Create a group for your flat, a trip or a meal. You manage the bills and share a summary."))
                    .listRowBackground(Color.clear)
            }
            ForEach(groups.filter { !$0.archived }) { group in row(group) }
            Button("New group", systemImage: "person.2.badge.plus") { creating = true }
            if groups.contains(where: \.archived) {
                Section("Archived") {
                    ForEach(groups.filter(\.archived)) { group in row(group) }
                }
            }
        }.navigationTitle("Groups")
            .sheet(isPresented: $creating) { GroupEditor() }
    }

    private func row(_ group: SplitGroup) -> some View {
        let totals = group.balances(payments)
        let status = totals.allSatisfy { $0 == 0 } ? "Settled" :
            totals[0] == 0 ? "Your share is settled" : totals[0] > 0 ? "You get \(totals[0].money)" : "You owe \((-totals[0]).money)"
        return NavigationLink {
            GroupDetail(group: group)
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 5) {
                    Text(group.name).font(.headline)
                    Text("\(group.members.indices.filter(group.isActive).count) people · \(status)")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            } icon: { Image(systemName: "person.2.fill").foregroundStyle(Color.jade) }
            .padding(.vertical, 5)
        }
    }
}
