import SwiftUI
import SwiftData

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
                RootTabView().id(generation)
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
                let result = try await DeviceAuthentication.verify(reason: "Unlock Rally")
                unlocked = result && phase != .background
                issue = nil
            } catch { issue = "Use Face ID or your device passcode to unlock." }
        }
    }
}

extension Notification.Name {
    static let walletReload = Notification.Name("RallyReload")
}
