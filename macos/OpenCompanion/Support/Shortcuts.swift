import AppIntents
import CoreSpotlight
import Foundation

// Actions for the Shortcuts app, Siri and Spotlight.

struct JoinNextMeetingIntent: AppIntent {
    static let title: LocalizedStringResource = "Join Next Meeting"
    static let description = IntentDescription("Joins the online meeting that is on now or next today.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = AppModel.shared
        await model.calendar.ensure()
        guard let event = model.calendar.upNext, let url = event.joinURL else {
            return .result(dialog: "There's no online meeting to join right now.")
        }
        Launcher.join(url)
        return .result(dialog: "Joining \(event.subject).")
    }
}

struct NextMeetingIntent: AppIntent {
    static let title: LocalizedStringResource = "What's Next"
    static let description = IntentDescription("Tells you the meeting that is on now or next today.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
        let model = AppModel.shared
        await model.calendar.ensure()
        let summary = Self.summary(of: model.calendar.upNext, now: Date())
        return .result(value: summary, dialog: "\(summary)")
    }

    @MainActor static func summary(of event: CalendarEvent?, now: Date) -> String {
        guard let event else { return "Nothing else is on your calendar today." }
        let place = event.location.map { " (\($0))" } ?? ""
        if event.start <= now { return "\(event.subject) is on now, until \(event.end.shortTime)\(place)." }
        return "\(event.subject) at \(event.start.shortTime), in \(Formats.duration(event.start.timeIntervalSince(now)))\(place)."
    }
}

struct BlockFocusTimeIntent: AppIntent {
    static let title: LocalizedStringResource = "Block Focus Time"
    static let description = IntentDescription("Blocks the next free stretch of your working hours on your calendar.")
    static let openAppWhenRun = false

    @Parameter(title: "Minutes", default: 60, inclusiveRange: (15, 240))
    var minutes: Int

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = AppModel.shared
        await model.calendar.ensure()
        guard let slot = model.calendar.workingHours.nextFreeSlot(of: Double(minutes * 60), after: Date(), around: model.calendar.events) else {
            return .result(dialog: "There's no free time that long in your working hours.")
        }
        var meeting = NewMeeting(subject: "Focus time", start: slot.start, end: slot.end)
        meeting.isTeamsMeeting = false
        meeting.showAs = "Busy"
        try await model.calendar.create(meeting)
        return .result(dialog: "Blocked \(slot.start.formatted(.dateTime.weekday(.wide))) at \(slot.start.shortTime).")
    }
}

struct CompanionShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: JoinNextMeetingIntent(), phrases: ["Join my next meeting in \(.applicationName)", "Join my meeting with \(.applicationName)"],
                    shortTitle: "Join Next Meeting", systemImageName: "video")
        AppShortcut(intent: NextMeetingIntent(), phrases: ["What's next in \(.applicationName)", "What's my next meeting in \(.applicationName)"],
                    shortTitle: "What's Next", systemImageName: "calendar")
        AppShortcut(intent: BlockFocusTimeIntent(), phrases: ["Block focus time in \(.applicationName)"],
                    shortTitle: "Block Focus Time", systemImageName: "moon")
    }
}

/// A Focus filter: in System Settings > Focus, a Focus can silence meeting reminders.
struct MeetingReminderFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Meeting Reminders"
    static let description: IntentDescription? = IntentDescription("Silence Open Companion's meeting reminders while this Focus is on.")

    // The system runs this with the default when the Focus ends, so the default is "not silenced".
    @Parameter(title: "Silence meeting reminders", default: false)
    var silence: Bool

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: silence ? "Meeting reminders silenced" : "Meeting reminders on")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(silence, forKey: MeetingNotifier.focusSilencedKey)
        AppModel.shared.rescheduleNotifications()
        return .result()
    }
}

/// Puts upcoming meetings in Spotlight, on this Mac only.
enum SpotlightIndex {
    static let enabledKey = "spotlightMeetings"
    nonisolated private static let domain = "meetings"

    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    /// What Spotlight shows for one meeting. Plain values, so the indexing can happen off the main thread.
    nonisolated struct Entry: Sendable {
        var id: String
        var title: String
        var detail: String
        var start: Date
        var end: Date
        var location: String?
    }

    static func update(with events: [CalendarEvent], now: Date = Date()) {
        let entries = isEnabled ? Self.entries(for: events, now: now) : []
        Task.detached {
            let index = CSSearchableIndex.default()
            try? await index.deleteSearchableItems(withDomainIdentifiers: [domain])
            if !entries.isEmpty { try? await index.indexSearchableItems(items(from: entries)) }
        }
    }

    static func entries(for events: [CalendarEvent], now: Date) -> [Entry] {
        events
            .filter { !$0.isCancelled && $0.end > now && $0.start < now.addingTimeInterval(30 * 86_400) }
            .prefix(300)
            .map { event in
                let when = event.start.formatted(.dateTime.weekday(.wide).month().day()) + ", " + Formats.timeRange(event)
                return Entry(id: event.id, title: event.subject, detail: ([when] + event.subtitleParts).joined(separator: " · "),
                             start: event.start, end: event.end, location: event.location)
            }
    }

    static func items(for events: [CalendarEvent], now: Date) -> [CSSearchableItem] { items(from: entries(for: events, now: now)) }

    nonisolated static func items(from entries: [Entry]) -> [CSSearchableItem] {
        entries.map { entry in
            let attributes = CSSearchableItemAttributeSet(contentType: .content)
            attributes.title = entry.title
            attributes.contentDescription = entry.detail
            attributes.startDate = entry.start
            attributes.endDate = entry.end
            attributes.namedLocation = entry.location
            let item = CSSearchableItem(uniqueIdentifier: entry.id, domainIdentifier: domain, attributeSet: attributes)
            item.expirationDate = entry.end
            return item
        }
    }
}
