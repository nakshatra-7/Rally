import SwiftUI
import SwiftData
import LocalAuthentication
import UserNotifications
import UniformTypeIdentifiers

enum WalletNotifications {
    static func review() {
        guard UserDefaults.standard.bool(forKey: "reviewNotices") else { return }
        let content = UNMutableNotificationContent()
        content.title = "Rally"
        content.body = "A payment needs review."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "wallet.review", content: content, trigger: nil))
    }

    @MainActor static func refresh(_ context: ModelContext) {
        guard context.container === Ledger.container else { return }
        let center = UNUserNotificationCenter.current()
        guard let records = try? context.fetch(FetchDescriptor<WalletRecord>()),
              let items = try? context.fetch(FetchDescriptor<Payment>()) else { return }
        center.removeAllPendingNotificationRequests()
        guard UserDefaults.standard.bool(forKey: "planNotices") else { return }
        var scheduled = 0
        for offset in 0...11 {
            let date = SpendingReport.offset(.now, by: offset)
            for entry in records where entry.plan?.recurring == true && entry.plan?.reminder == true && !entry.resolved {
                guard scheduled < 60, entry.occurrence(date, items: items, records: records) == nil else { continue }
                let calendar = Month.calendar
                let when = calendar.date(byAdding: .hour, value: 9, to: entry.due(date))!
                guard when > Date.now else { continue }
                let content = UNMutableNotificationContent()
                content.title = "Rally"
                content.body = "An expected payment is due. Check your recurring payments."
                let parts = calendar.dateComponents([.year, .month, .day, .hour, .timeZone], from: when)
                let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
                center.add(UNNotificationRequest(identifier: "\(entry.id)-\(when.timeIntervalSince1970)", content: content, trigger: trigger))
                scheduled += 1
            }
        }
    }
}

struct PrivateRally: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.modelContext) private var context
    @AppStorage("walletLock") private var enabled = false
    @State private var unlocked = false
    @State private var authenticating = false
    @State private var issue: String?
    @State private var generation = UUID()

    var body: some View {
        ZStack {
            if !enabled || unlocked {
                RallyTabs().id(generation)
            } else {
                VStack(spacing: 20) {
                    Image(systemName: "lock.shield.fill").font(.largeTitle).foregroundStyle(Color.jade)
                    Button("Unlock Rally") { authenticate() }.buttonStyle(.borderedProminent)
                    if let issue { Text(issue).font(.caption) }
                }.padding()
            }
            if phase != .active && enabled { Color(uiColor: .systemBackground).ignoresSafeArea() }
        }
        .task { WalletNotifications.refresh(context); authenticate() }
        .onChange(of: phase) { _, value in
            if value == .background { unlocked = false }
            if value == .active { authenticate() }
        }
        .onChange(of: enabled) { _, value in unlocked = value }
        .onReceive(NotificationCenter.default.publisher(for: .walletReload)) { _ in generation = UUID() }
    }

    private func authenticate() {
        guard enabled && !unlocked && !authenticating else { return }
        authenticating = true
        Task {
            defer { authenticating = false }
            do {
                let result = try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock Rally")
                unlocked = result && phase != .background
                issue = nil
            } catch { issue = "Use Face ID or your device passcode to unlock." }
        }
    }
}

extension Notification.Name {
    static let walletReload = Notification.Name("RallyReload")
}

private struct WalletFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .commaSeparatedText] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct RallySettings: View {
    @Environment(\.modelContext) private var context
    @Environment(\.categoryCatalog) private var catalog
    @Query(sort: \Payment.date, order: .reverse) private var payments: [Payment]
    @AppStorage("walletLock") private var lock = false
    @AppStorage("reviewNotices") private var review = false
    @AppStorage("planNotices") private var reminders = false
    @State private var issue: String?
    @State private var importing = false
    @State private var exporting = false
    @State private var csv = false
    @State private var file: WalletFile?
    @State private var backup: WalletArchive?
    @State private var restoring = false
    @State private var erasing = false
    @State private var status = ""

    var body: some View {
        Form {
            Section("Manage") {
                NavigationLink("Wallets") { AccountsView() }
                NavigationLink("Categories and rules") { CategoriesView() }
                NavigationLink("Capture and reconciliation") { ReviewCenter() }
                NavigationLink("Recurring payments") { PlanList() }
            }
            Section {
                Toggle("Lock when closed", isOn: Binding(get: { lock }, set: { enabled in
                    Task {
                        do {
                            if try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Change your wallet lock") {
                                lock = enabled
                            }
                        } catch { issue = error.localizedDescription }
                    }
                }))
            } footer: { Text("Use Face ID or your device passcode when returning to the app. Shortcuts can still record alerts.") }
            Section {
                Toggle("New payments needing review", isOn: permission($review))
                Toggle("Recurring payment reminders", isOn: permission($reminders))
            } footer: { Text("Reminders are scheduled for 9 am India time on the due date. Notification text omits names and amounts.") }
            Section {
                Button("Save full backup", systemImage: "externaldrive") { export(false) }
                Button("Export transactions as CSV", systemImage: "tablecells") { export(true) }
                Button("Restore backup", systemImage: "arrow.clockwise") { importing = true }
                if !status.isEmpty { Text(status).font(.caption) }
            } header: { Text("Local data") } footer: {
                Text("Files are unencrypted. Store them privately. Backups include rules, UPI IDs, notes and statements. CSV is for analysis only. Device settings stay on this device.")
            }
            Button("Erase local wallet data", role: .destructive) { erasing = true }
        }.navigationTitle("Settings")
            .fileExporter(isPresented: $exporting, document: file, contentType: csv ? .commaSeparatedText : .json,
                          defaultFilename: csv ? "Rally transactions" : "Rally backup") { result in
                do { _ = try result.get(); status = "File saved." } catch { issue = error.localizedDescription }
                file = nil
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                do {
                    let url = try result.get()
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let draft = try JSONDecoder().decode(WalletArchive.self, from: Data(contentsOf: url))
                    try draft.validate()
                    backup = draft
                    restoring = true
                } catch { issue = error.localizedDescription }
            }
            .confirmationDialog("Replace the local ledger?", isPresented: $restoring, presenting: backup) { draft in
                Button("Replace wallet from backup", role: .destructive) { replace(draft) }
            } message: { draft in
                Text("Backup from \(draft.created.formatted()) with \(draft.payments.count) payments and \(draft.groups.count) groups. Unsaved local changes and newer records will be lost.")
            }
            .confirmationDialog("Permanently erase payments, groups, rules, wallets and statements?", isPresented: $erasing) {
                Button("Erase all local data", role: .destructive) {
                    do {
                        let store = try Ledger.makeStore(inMemory: true)
                        replace(try WalletArchive(store.mainContext))
                    } catch { issue = error.localizedDescription }
                }
            }.issue($issue)
    }

    private func permission(_ setting: Binding<Bool>) -> Binding<Bool> {
        Binding(get: { setting.wrappedValue }, set: { state in
            Task {
                do {
                    if state {
                        let ok = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                        guard ok else { issue = "Enable notifications for Rally in iPhone Settings."; return }
                    }
                    setting.wrappedValue = state
                    WalletNotifications.refresh(context)
                } catch { issue = error.localizedDescription }
            }
        })
    }

    private func replace(_ draft: WalletArchive) {
        do {
            try draft.restore(context)
            WalletNotifications.refresh(context)
            NotificationCenter.default.post(name: .walletReload, object: nil)
        } catch { issue = error.localizedDescription }
    }

    private func export(_ asCSV: Bool) {
        do {
            csv = asCSV
            let data = asCSV ? Data(WalletArchive.csv(payments, catalog: catalog).utf8) : try JSONEncoder().encode(WalletArchive(context))
            file = WalletFile(data: data)
            exporting = true
        } catch { issue = error.localizedDescription }
    }
}
