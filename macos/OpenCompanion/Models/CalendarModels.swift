import Foundation

nonisolated struct CalendarEvent: Identifiable, Hashable, Sendable {
    var id: String
    var subject: String
    var start: Date
    var end: Date
    var isAllDay = false
    var isCancelled = false
    /// Free, Tentative, Busy, Oof, WorkingElsewhere or Unknown.
    var showAs = "Busy"
    /// None, Organizer, TentativelyAccepted, Accepted, Declined or NotResponded.
    var response = "None"
    var location: String?
    var organizer: String?
    var organizerEmail: String?
    var isOrganizer = false
    var isRecurring = false
    var categories: [String] = []
    var joinURL: URL?
    var webLink: URL?
    var preview: String?
    /// For one meeting of a repeating series, the id of the series itself.
    var seriesMasterID: String?

    var category: String? { categories.first }
    var isDeclined: Bool { response == "Declined" }
    var isTentative: Bool {
        !isOrganizer && (showAs == "Tentative" || response == "TentativelyAccepted" || response == "NotResponded")
    }
    /// All-day events and anything a day or longer sit in the all-day strip, not the timeline.
    var isDayLong: Bool { isAllDay || end.timeIntervalSince(start) >= 86_400 }

    /// An invitation from someone else that is still waiting for your answer.
    var needsResponse: Bool {
        !isOrganizer && !isCancelled && (response == "NotResponded" || response == "None")
    }
    /// Whether Accept, Tentative and Decline apply: you can't answer your own or a cancelled meeting.
    var canRespond: Bool { !isOrganizer && !isCancelled }

    // Non-optional values for sorting a table by.
    var organizerName: String { organizer ?? organizerEmail ?? "" }
    var locationName: String { location ?? "" }
    var duration: TimeInterval { end.timeIntervalSince(start) }
    /// Orders responses with the ones needing attention first.
    var responseRank: Int {
        if isCancelled { return 5 }
        switch response {
        case "NotResponded", "None": return isOrganizer ? 4 : 0
        case "TentativelyAccepted": return 1
        case "Accepted": return 2
        case "Declined": return 3
        default: return 4
        }
    }
    var responseTitle: String {
        if isCancelled { return "Cancelled" }
        if isOrganizer { return "Organizer" }
        switch response {
        case "Accepted": return "Accepted"
        case "TentativelyAccepted": return "Tentative"
        case "Declined": return "Declined"
        default: return "Not responded"
        }
    }

    /// Location and organizer, skipping the organizer on your own meetings.
    var subtitleParts: [String] {
        [location, isOrganizer ? nil : organizer].compactMap { $0 }
    }
}

struct CalendarData {
    var events: [CalendarEvent]
    /// Category display name -> Outlook colour preset ("Preset0"..."Preset24" or "None").
    var categories: [String: String]
}

struct Attendee: Identifiable, Hashable {
    var name: String
    var email: String?
    /// Required, Optional or Resource.
    var type: String
    var response: String

    var id: String { (email ?? name).lowercased() + "|" + type }
}

/// The parts of an event that are only loaded when you open it.
struct EventDetail {
    var body: String
    var attendees: [Attendee]
    var joinURL: URL?
    var responseRequested: Bool
    var response: String
    var conferenceID: String?
    var tollNumber: String?
}

/// Someone's availability during one slot of time.
nonisolated enum BusyStatus: Int, Sendable {
    case free, elsewhere, tentative, busy, outOfOffice
    /// No information, for example someone outside your organization.
    case unknown = -1

    /// Reads Microsoft Graph's names ("busy", "oof"...) or its one-digit availability codes.
    init(_ text: String) {
        switch text.lowercased() {
        case "free", "0": self = .free
        case "tentative", "1": self = .tentative
        case "busy", "2": self = .busy
        case "oof", "3": self = .outOfOffice
        case "workingelsewhere", "4": self = .elsewhere
        default: self = .unknown
        }
    }

    var title: String {
        switch self {
        case .free: "Free"
        case .elsewhere: "Working elsewhere"
        case .tentative: "Tentative"
        case .busy: "Busy"
        case .outOfOffice: "Out of office"
        case .unknown: "No information"
        }
    }
    /// Whether a meeting can be put here without clashing with something.
    var isAvailable: Bool { self == .free || self == .elsewhere }
}

/// Free/busy for a group of people over one stretch of time, cut into equal slots.
struct FreeBusy {
    var start: Date
    var slotMinutes: Int
    /// Lowercased email address -> one status per slot.
    var people: [String: [BusyStatus]]

    func slotIndex(for date: Date) -> Int { Int((date.timeIntervalSince(start) / Double(slotMinutes * 60)).rounded(.down)) }
    func date(ofSlot index: Int) -> Date { start.addingTimeInterval(Double(index * slotMinutes * 60)) }

    /// The worst status someone has anywhere in a period; nil when we know nothing about them.
    func status(of email: String, from: Date, to: Date) -> BusyStatus? {
        guard let slots = people[email.lowercased()], !slots.isEmpty else { return nil }
        let first = max(0, slotIndex(for: from))
        let last = min(slots.count - 1, slotIndex(for: to.addingTimeInterval(-1)))
        guard first <= last else { return nil }
        let known = slots[first...last].filter { $0 != .unknown }
        return known.isEmpty ? .unknown : known.max { $0.rawValue < $1.rawValue }
    }

    /// Start times, on slot boundaries inside `window`, where everyone we have information for is available.
    func openings(lasting duration: TimeInterval, for emails: [String], within window: DateInterval, limit: Int = 6) -> [Date] {
        var result: [Date] = []
        var candidate = window.start
        while candidate.addingTimeInterval(duration) <= window.end, result.count < limit {
            let end = candidate.addingTimeInterval(duration)
            let clash = emails.contains { email in
                guard let status = status(of: email, from: candidate, to: end) else { return false }
                return !(status.isAvailable || status == .unknown)
            }
            if !clash { result.append(candidate) }
            candidate = candidate.addingTimeInterval(Double(slotMinutes * 60))
        }
        return result
    }
}

/// A meeting to create on your calendar and invite people to.
struct NewMeeting {
    var subject: String
    var start: Date
    var end: Date
    var required: [Recipient] = []
    var optional: [Recipient] = []
    var location = ""
    var notes = ""
    /// Whether `notes` is formatted (HTML) rather than plain text.
    var notesAreHTML = false
    /// Adds a Teams link to the meeting.
    var isTeamsMeeting = true
    /// Rooms to book, invited as resources.
    var rooms: [Recipient] = []
    /// Runs from the start day's midnight for whole days; the times of `start` and `end` are ignored.
    var isAllDay = false
    var recurrence: Recurrence?
    /// How the time shows on your calendar ("Busy", "Free"...); nil leaves Outlook's default.
    var showAs: String?
}

/// The hours and days you normally work, from your Outlook settings.
struct WorkingHours: Equatable {
    /// Minutes after midnight.
    var start = 8 * 60
    var end = 17 * 60
    /// Calendar weekday numbers, 1 for Sunday.
    var days: Set<Int> = [2, 3, 4, 5, 6]

    /// The working part of a day, or nil for a day off.
    func interval(on day: Date, calendar: Calendar = .current) -> DateInterval? {
        let midnight = calendar.startOfDay(for: day)
        guard days.contains(calendar.component(.weekday, from: midnight)), end > start else { return nil }
        return DateInterval(start: midnight.addingTimeInterval(Double(start * 60)), end: midnight.addingTimeInterval(Double(end * 60)))
    }

    /// The first gap of at least `length` in working hours, at or after `from`, looking up to two weeks ahead.
    /// Starts on a quarter hour.
    func nextFreeSlot(of length: TimeInterval, after from: Date, around events: [CalendarEvent], calendar: Calendar = .current) -> DateInterval? {
        let busy = events.filter(\.blocksTime).map { DateInterval(start: $0.start, end: max($0.end, $0.start)) }.sorted { $0.start < $1.start }
        let quarter = 900.0
        for offset in 0..<14 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: from), let hours = interval(on: day, calendar: calendar) else { continue }
            var candidate = max(hours.start, from)
            candidate = Date(timeIntervalSinceReferenceDate: (candidate.timeIntervalSinceReferenceDate / quarter).rounded(.up) * quarter)
            while candidate.addingTimeInterval(length) <= hours.end {
                let slot = DateInterval(start: candidate, duration: length)
                if let clash = busy.first(where: { $0.start < slot.end && $0.end > slot.start }) {
                    candidate = Date(timeIntervalSinceReferenceDate: (clash.end.timeIntervalSinceReferenceDate / quarter).rounded(.up) * quarter)
                } else {
                    return slot
                }
            }
        }
        return nil
    }
}

/// How a new meeting repeats.
struct Recurrence: Equatable {
    enum Frequency: String, CaseIterable, Identifiable {
        case daily, weekdays, weekly, everyTwoWeeks, monthly

        var id: String { rawValue }
        var title: String {
            switch self {
            case .daily: "Every day"
            case .weekdays: "Every weekday"
            case .weekly: "Every week"
            case .everyTwoWeeks: "Every 2 weeks"
            case .monthly: "Every month"
            }
        }
    }

    enum End: Equatable {
        case never
        case after(Int)
        case on(Date)
    }

    var frequency: Frequency
    var end = End.never
}

extension CalendarEvent {
    /// Whether this takes up time on your calendar, for spotting double-bookings.
    var blocksTime: Bool { !isCancelled && !isDeclined && !isAllDay && showAs != "Free" }

    /// For each event that overlaps another, the subjects it clashes with.
    static func conflicts(in events: [CalendarEvent]) -> [String: [String]] {
        let busy = events.filter(\.blocksTime).sorted { $0.start < $1.start }
        var result: [String: [String]] = [:]
        for (index, event) in busy.enumerated() {
            for other in busy[(index + 1)...] {
                if other.start >= event.end { break }
                result[event.id, default: []].append(other.subject)
                result[other.id, default: []].append(event.subject)
            }
        }
        return result
    }
}

/// Changes to a meeting you organize. Anything left nil is not touched.
struct MeetingChanges {
    var subject: String?
    var location: String?
    var start: Date?
    var end: Date?
    /// The complete new invite list (it replaces the old one), including any rooms.
    var attendees: [Attendee]?
    /// New notes as HTML.
    var notesHTML: String?

    var isEmpty: Bool { subject == nil && location == nil && start == nil && end == nil && attendees == nil && notesHTML == nil }
}

/// How a response is delivered.
struct ResponseOptions: Equatable {
    var notifyOrganizer = true
    /// An optional note sent to the organizer with the response.
    var comment = ""
    /// Answer every meeting in a repeating series rather than just the one selected.
    var wholeSeries = false
}

/// What happened when responding to several invitations.
struct ResponseOutcome {
    var succeeded = 0
    var failures: [(subject: String, reason: String)] = []
}

enum MeetingResponse: String, CaseIterable, Identifiable {
    case accept, tentative, decline

    var id: String { rawValue }
    var title: String {
        switch self {
        case .accept: "Accept"
        case .tentative: "Tentative"
        case .decline: "Decline"
        }
    }
    var symbol: String {
        switch self {
        case .accept: "checkmark.circle"
        case .tentative: "questionmark.circle"
        case .decline: "xmark.circle"
        }
    }
    var pastTense: String {
        switch self {
        case .accept: "Accepted"
        case .tentative: "Tentatively accepted"
        case .decline: "Declined"
        }
    }
    var presentTense: String {
        switch self {
        case .accept: "Accepting"
        case .tentative: "Tentatively accepting"
        case .decline: "Declining"
        }
    }
    /// The Outlook REST action name.
    var action: String {
        switch self {
        case .accept: "accept"
        case .tentative: "tentativelyaccept"
        case .decline: "decline"
        }
    }
    /// The `ResponseStatus.Response` value an event has after this response.
    var status: String {
        switch self {
        case .accept: "Accepted"
        case .tentative: "TentativelyAccepted"
        case .decline: "Declined"
        }
    }
}

/// Packs overlapping events into side-by-side columns for the day timeline.
enum TimelineLayout {
    struct Slot: Equatable {
        var column: Int
        var columns: Int
        /// How many columns the event covers; it widens to the right while there is room.
        var span: Int
    }

    /// `items` are (start, end) in minutes and must be sorted by start. Returns one slot per item.
    static func pack(_ items: [(start: Double, end: Double)]) -> [Slot] {
        var slots = Array(repeating: Slot(column: 0, columns: 1, span: 1), count: items.count)
        var cluster: [Int] = []
        var clusterEnd = -Double.infinity

        func flush() {
            var columnEnds: [Double] = []
            for i in cluster {
                if let c = columnEnds.firstIndex(where: { $0 <= items[i].start }) {
                    columnEnds[c] = items[i].end
                    slots[i].column = c
                } else {
                    slots[i].column = columnEnds.count
                    columnEnds.append(items[i].end)
                }
            }
            for i in cluster {
                slots[i].columns = columnEnds.count
                var span = 1
                var k = slots[i].column + 1
                while k < columnEnds.count {
                    let blocked = cluster.contains { o in
                        slots[o].column == k && items[o].start < items[i].end && items[o].end > items[i].start
                    }
                    if blocked { break }
                    span += 1
                    k += 1
                }
                slots[i].span = span
            }
            cluster = []
        }

        for i in items.indices {
            if items[i].start >= clusterEnd, !cluster.isEmpty { flush() }
            cluster.append(i)
            clusterEnd = max(clusterEnd, items[i].end)
        }
        if !cluster.isEmpty { flush() }
        return slots
    }
}
