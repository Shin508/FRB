import Foundation
import UserNotifications

struct StudyAlert:Equatable {
    let id:String
    let title:String
    let date:Date
}

actor StudyAlerts {
    static let shared = StudyAlerts()
    private var generation = 0
    func reconcile(_ items:[StudyAlert],enabled:Bool,minutes:Int) async throws {
        generation += 1
        let current = generation
        let center = UNUserNotificationCenter.current()
        let existing = await center.pendingNotificationRequests().filter { $0.identifier.hasPrefix("stefy.study.") }
        guard current == generation else { return }
        let upcoming = enabled ? items.filter { $0.date.addingTimeInterval(-Double(minutes)*60) > Date() }.sorted { $0.date < $1.date } : []
        let wanted = Array(upcoming.prefix(48))
        let ids = Set(wanted.map { "stefy.study." + $0.id })
        center.removePendingNotificationRequests(withIdentifiers:existing.map(\.identifier).filter { !ids.contains($0) })
        for item in wanted {
            guard current == generation else { return }
            let content = UNMutableNotificationContent()
            content.title = "Francesco Redi · Scadenza"
            content.body = "Hai una scadenza in arrivo."
            content.sound = .default
            let fire = item.date.addingTimeInterval(-Double(minutes)*60)
            var parts = SchoolTime.calendar.dateComponents([.year,.month,.day,.hour,.minute,.second],from:fire)
            parts.timeZone = SchoolTime.calendar.timeZone
            let request = UNNotificationRequest(identifier:"stefy.study." + item.id,content:content,
                            trigger:UNCalendarNotificationTrigger(dateMatching:parts,repeats:false))
            try await center.add(request)
        }
    }
}

