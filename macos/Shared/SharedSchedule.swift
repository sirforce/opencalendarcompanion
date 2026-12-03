import Foundation
import Security

/// One meeting as the widgets need it.
nonisolated struct WidgetEvent: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var subject: String
    var start: Date
    var end: Date
    var isAllDay = false
    var location: String?
    var joinURL: URL?
    /// The category colour as 0xRRGGBB.
    var color: UInt32 = 0x0078D4
}

/// The schedule the app hands to its widgets, through the container they share.
/// Sharing needs the app to be signed with a developer team; without one there is no shared
/// container and the widgets have nothing to show.
nonisolated enum SharedSchedule {
    struct Snapshot: Codable, Sendable {
        var updated: Date
        var events: [WidgetEvent]
    }

    /// The app group this build is entitled to, read from its own signature so no team ID is written in code.
    static var groupIdentifier: String? {
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, "com.apple.security.application-groups" as CFString, nil) as? [String] else { return nil }
        return value.first
    }

    private static var fileURL: URL? {
        guard let group = groupIdentifier else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appendingPathComponent("schedule.json")
    }

    static var isAvailable: Bool { fileURL != nil }

    /// Saves upcoming events for the widgets. Returns false when there is no shared container.
    @discardableResult
    static func write(_ events: [WidgetEvent], now: Date = Date()) -> Bool {
        guard let url = fileURL, let data = try? JSONEncoder().encode(Snapshot(updated: now, events: events)) else { return false }
        return (try? data.write(to: url, options: .atomic)) != nil
    }

    static func read() -> Snapshot? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }

    /// The meeting on now, or else the next one today that hasn't ended.
    static func next(in events: [WidgetEvent], at date: Date, calendar: Calendar = .current) -> WidgetEvent? {
        events.filter { !$0.isAllDay && $0.end > date && calendar.isDate($0.start, inSameDayAs: date) }.min { $0.start < $1.start }
    }

    /// What is left of the day: all-day events first, then by time.
    static func remaining(in events: [WidgetEvent], on date: Date, calendar: Calendar = .current) -> [WidgetEvent] {
        let dayStart = calendar.startOfDay(for: date)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
        return events
            .filter { $0.start < dayEnd && $0.end > max(date, dayStart) && !($0.isAllDay && $0.end == dayStart) }
            .sorted { ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start) }
    }
}
