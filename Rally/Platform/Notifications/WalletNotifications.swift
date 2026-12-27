import Foundation
import SwiftData
import UserNotifications

enum WalletNotifications {
    static func review() {
        guard UserDefaults.standard.bool(forKey: "reviewNotices") else { return }
        let content = UNMutableNotificationContent()
        content.title = "Rally"
        content.body = "A payment needs review."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "wallet.review", content: content, trigger: nil))
    }

    @MainActor static func refresh(_ context: ModelContext) {
        guard !AppContainer.isTestRun, context.container === Ledger.container else { return }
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
