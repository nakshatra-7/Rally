import SwiftUI
import SwiftData

struct GroupEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var close
    let group: SplitGroup?
    @State private var name: String
    @State private var ownName: String
    @State private var others: [String]
    @State private var inactive: Set<Int>
    @State private var additions = ""
    @State private var issue: String?

    init(group: SplitGroup? = nil) {
        self.group = group
        _name = State(initialValue: group?.name ?? "")
        _ownName = State(initialValue: group?.shareName ?? "")
        _others = State(initialValue: Array(group?.members.dropFirst() ?? []))
        _inactive = State(initialValue: Set(group?.inactive ?? []))
    }

    private var names: [String] {
        others.map(\.clean) + additions.components(separatedBy: ",").map(\.clean).filter { !$0.isEmpty }
    }

    private var valid: Bool {
        let all = names + ["You"]
        let alias = ownName.clean.isEmpty ? "Me" : ownName.clean
        return !name.clean.isEmpty && names.count > inactive.count && !names.contains("") &&
            Set(all.map(\.normalizedMerchant)).count == all.count &&
            !names.contains { $0.normalizedMerchant == alias.normalizedMerchant }
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Group name", text: $name)
                Section {
                    TextField("Your name for sharing (optional)", text: $ownName)
                } footer: { Text("In the app you appear as You. The summary uses this name or Me.") }
                if !others.isEmpty {
                    Section {
                        ForEach(others.indices, id: \.self) { i in
                            HStack {
                                TextField("Name", text: $others[i])
                                Toggle("Active", isOn: Binding(
                                    get: { !inactive.contains(i + 1) },
                                    set: { active in
                                        if active { inactive.remove(i + 1) } else { inactive.insert(i + 1) }
                                    }
                                )).labelsHidden().accessibilityLabel("Include \(others[i]) in new bills")
                            }
                        }
                    } header: { Text("Active members") } footer: {
                        Text("Turn off a member to leave them out of new bills. Their existing balances and history stay intact.")
                    }
                }
                Section {
                    TextField("Asha, Ravi", text: $additions, axis: .vertical)
                } header: { Text("Add members") } footer: {
                    Text("Separate names with commas. Use unique names and keep at least one other person active.")
                }
            }.navigationTitle(group == nil ? "New group" : "Manage group").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { close() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(group == nil ? "Create" : "Save", action: save).disabled(!valid)
                    }
                }.issue($issue)
        }
    }

    private func save() {
        guard valid else { return }
        let target = group ?? SplitGroup(name: name.clean, others: names)
        do {
            try Ledger.save(context) {
                if group == nil { context.insert(target) }
                if group != nil && target.members != ["You"] + names {
                    let renamed = ["You"] + names
                    let records = try context.fetch(FetchDescriptor<Payment>())
                    for item in records where item.groupID == target.id && item.method == "Group" && item.kind == .settlement {
                        if let to = item.receiver { item.name = "\(renamed[item.payer]) → \(renamed[to])" }
                    }
                }
                target.name = name.clean
                target.members = ["You"] + names
                target.shareName = ownName.clean.isEmpty ? nil : ownName.clean
                target.inactive = inactive.sorted()
            }
            close()
        } catch { issue = error.localizedDescription }
    }
}
