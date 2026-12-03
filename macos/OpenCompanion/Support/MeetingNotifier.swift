import Foundation
import UserNotifications

/// Posts a notification with a Join button shortly before each online meeting.
final class MeetingNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let enabledKey = "meetingNotifications"
    static let leadMinutesKey = "notificationLeadMinutes"
    /// Also remind at the moment the meeting starts.
    static let atStartKey = "notificationAtStart"
    /// Set by the Focus filter while a Focus that silences reminders is on.
    static let focusSilencedKey = "focusSilencesReminders"

    private static let category = "MEETING"
    nonisolated private static let joinAction = "JOIN"
    nonisolated private static let snoozeAction = "SNOOZE"
    nonisolated private static let urlKey = "joinURL"

    private let center = UNUserNotificationCenter.current()
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        super.init()
        center.delegate = self
        let join = UNNotificationAction(identifier: Self.joinAction, title: "Join", options: [.foreground])
        let snooze = UNNotificationAction(identifier: Self.snoozeAction, title: "Remind Me in 5 Minutes", options: [])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.category, actions: [join, snooze], intentIdentifiers: []),
        ])
    }

    var isEnabled: Bool { defaults.object(forKey: Self.enabledKey) as? Bool ?? true }
    var leadMinutes: Int { defaults.object(forKey: Self.leadMinutesKey) as? Int ?? 2 }

    /// Replaces all scheduled reminders with ones for the given events.
    func schedule(for events: [CalendarEvent]) {
        let enabled = isEnabled && !defaults.bool(forKey: Self.focusSilencedKey), lead = TimeInterval(leadMinutes * 60)
        let alsoAtStart = defaults.bool(forKey: Self.atStartKey) && lead > 0
        let upcoming = events
            .filter { $0.joinURL != nil && !$0.isAllDay && !$0.isCancelled && !$0.isDeclined }
            .filter { $0.start.timeIntervalSinceNow - lead > 5 && $0.start.timeIntervalSinceNow < 48 * 3600 }
            .sorted { $0.start < $1.start }
            .prefix(30)
        var requests: [UNNotificationRequest] = []
        for event in upcoming {
            let content = UNMutableNotificationContent()
            content.title = event.subject
            let provider = event.joinURL.map(MeetingLink.provider)?.rawValue ?? "Online"
            content.body = "\(event.start.shortTime) · \(provider) meeting" + (event.organizer.map { " · \($0)" } ?? "")
            content.sound = .default
            content.categoryIdentifier = Self.category
            content.interruptionLevel = .timeSensitive
            content.userInfo = [Self.urlKey: event.joinURL?.absoluteString ?? ""]
            let untilStart = event.start.timeIntervalSinceNow
            requests.append(UNNotificationRequest(identifier: "meeting-" + event.id, content: content,
                                                  trigger: UNTimeIntervalNotificationTrigger(timeInterval: untilStart - lead, repeats: false)))
            if alsoAtStart, let starting = content.mutableCopy() as? UNMutableNotificationContent {
                starting.body = "Starting now · \(provider) meeting"
                requests.append(UNNotificationRequest(identifier: "meeting-start-" + event.id, content: starting,
                                                      trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, untilStart), repeats: false)))
            }
        }
        Task {
            center.removeAllPendingNotificationRequests()
            guard enabled, !requests.isEmpty,
                  (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            for request in requests { try? await center.add(request) }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        if response.actionIdentifier == Self.snoozeAction {
            // The same reminder again, five minutes from now.
            let original = response.notification.request
            let again = UNNotificationRequest(identifier: original.identifier + "-snoozed", content: original.content,
                                              trigger: UNTimeIntervalNotificationTrigger(timeInterval: 5 * 60, repeats: false))
            try? await center.add(again)
            return
        }
        guard response.actionIdentifier == Self.joinAction || response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let link = response.notification.request.content.userInfo[Self.urlKey] as? String,
              let url = URL(string: link) else { return }
        await MainActor.run { Launcher.join(url) }
    }
}
