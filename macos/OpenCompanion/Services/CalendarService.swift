import Foundation
import os

protocol CalendarSource: AnyObject {
    func load(from start: Date, to end: Date) async throws -> CalendarData
    func detail(for event: CalendarEvent) async throws -> EventDetail
    /// `eventID` may be a single meeting or a series.
    func respond(toEventID eventID: String, with response: MeetingResponse, comment: String, notifyOrganizer: Bool) async throws
    /// Free/busy for the given addresses. Anything exactly matching `ignoring` (the meeting
    /// being moved) is left out, so its own slot doesn't count against it.
    func freeBusy(for emails: [String], from start: Date, to end: Date, slotMinutes: Int, ignoring: DateInterval?) async throws -> FreeBusy
    /// Moves a meeting you organize. Outlook sends the update to everyone invited.
    func reschedule(eventID: String, start: Date, end: Date) async throws
    /// Creates a meeting on your calendar. Outlook sends the invitations.
    func create(_ meeting: NewMeeting) async throws
    /// Changes a meeting you organize. Outlook sends the update to everyone invited.
    func update(eventID: String, changes: MeetingChanges) async throws
    /// Cancels a meeting you organize, telling everyone invited, with an optional message.
    func cancel(eventID: String, comment: String) async throws
    /// Removes an event from your calendar without telling anyone.
    func delete(eventID: String) async throws
    /// Answers an invitation (tentatively or by declining) while suggesting another time to the organizer.
    func proposeNewTime(eventID: String, start: Date, end: Date, response: MeetingResponse, comment: String) async throws
    /// Sends a copy of the invitation to more people.
    func forward(eventID: String, to recipients: [Recipient], comment: String) async throws
    /// The meeting rooms your organization lists.
    func rooms() async throws -> [Recipient]
    func workingHours() async throws -> WorkingHours
    /// Someone else's calendar, as far as they have shared it with you.
    func events(of email: String, from start: Date, to end: Date) async throws -> [CalendarEvent]
}

/// Reads the signed-in user's calendar from the Outlook REST API (the same API Outlook on the web uses).
final class OutlookCalendarService: CalendarSource {
    private static let select = "Subject,Start,End,Categories,IsOnlineMeeting,OnlineMeeting,OnlineMeetingUrl,ShowAs,ResponseStatus,Location,Organizer,IsAllDay,IsCancelled,Type,WebLink,IsOrganizer,BodyPreview,SeriesMasterId"
    private static let detailSelect = "Body,Attendees,OnlineMeeting,OnlineMeetingUrl,ResponseRequested,ResponseStatus,Location"

    private static let log = Logger(subsystem: "io.github.opencalendarcompanion.OpenCompanion", category: "calendar")
    private let client: M365Client

    init(client: M365Client) { self.client = client }

    func load(from start: Date, to end: Date) async throws -> CalendarData {
        let categories = await loadCategories()
        var events: [CalendarEvent] = []
        var url: String? = "\(client.host)/api/v2.0/me/calendarview?startDateTime=\(Self.utc(start))&endDateTime=\(Self.utc(end))&$top=250&$orderby=Start/DateTime&$select=\(Self.select)"
        var pages = 0
        while let next = url, pages < 20 {
            let json = try await client.json(.outlook, url: next)
            events += json["value"].array.compactMap(Self.event)
            url = json["@odata.nextLink"].string
            pages += 1
        }
        return CalendarData(events: events, categories: categories)
    }

    private func loadCategories() async -> [String: String] {
        guard let json = try? await client.json(.outlook, url: "\(client.host)/api/v2.0/me/MasterCategories") else { return [:] }
        var result: [String: String] = [:]
        for category in json["value"].array {
            guard let name = category["DisplayName"].string else { continue }
            result[name.lowercased()] = category["Color"].string ?? "None"
        }
        return result
    }

    func detail(for event: CalendarEvent) async throws -> EventDetail {
        let url = "\(client.host)/api/v2.0/me/events/\(M365Client.escape(event.id))?$select=\(Self.detailSelect)"
        let json = try await client.json(.outlook, url: url, headers: ["Prefer": "outlook.body-content-type=\"text\""])
        return Self.detail(json, fallbackJoinURL: event.joinURL)
    }

    func respond(toEventID eventID: String, with response: MeetingResponse, comment: String, notifyOrganizer: Bool) async throws {
        let url = "\(client.host)/api/v2.0/me/events/\(M365Client.escape(eventID))/\(response.action)"
        _ = try await client.json(.outlook, method: "POST", url: url, body: ["Comment": comment, "SendResponse": notifyOrganizer])
    }

    func freeBusy(for emails: [String], from start: Date, to end: Date, slotMinutes: Int, ignoring: DateInterval?) async throws -> FreeBusy {
        var result = FreeBusy(start: start, slotMinutes: slotMinutes, people: [:])
        let slots = max(1, Int(end.timeIntervalSince(start)) / (slotMinutes * 60))
        let unique = Array(Set(emails.map { $0.lowercased() })).sorted()
        // The service takes at most 20 mailboxes per request.
        for chunk in stride(from: 0, to: unique.count, by: 20).map({ Array(unique[$0..<min($0 + 20, unique.count)]) }) {
            let json = try await schedules(for: chunk, from: start, to: end, slotMinutes: slotMinutes)
            result.people.merge(Self.freeBusy(json, start: start, slots: slots, slotMinutes: slotMinutes, ignoring: ignoring)) { _, new in new }
        }
        return result
    }

    /// Asks Outlook, then Microsoft Graph's copy of the same call if Outlook refuses. Outlook goes
    /// first because the sign-in's Graph token usually isn't allowed to read other people's calendars.
    private func schedules(for emails: [String], from start: Date, to end: Date, slotMinutes: Int) async throws -> JSON {
        let headers = ["Prefer": "outlook.timezone=\"UTC\""]
        func time(_ date: Date, _ dateKey: String, _ zoneKey: String) -> [String: Any] { [dateKey: Self.utcPlain(date), zoneKey: "UTC"] }
        do {
            let body: [String: Any] = ["Schedules": emails, "StartTime": time(start, "DateTime", "TimeZone"),
                                       "EndTime": time(end, "DateTime", "TimeZone"), "AvailabilityViewInterval": slotMinutes]
            return try await client.json(.outlook, method: "POST", url: "\(client.host)/api/beta/me/calendar/getschedule", body: body, headers: headers)
        } catch let outlookError {
            Self.log.info("Outlook free/busy failed (\(outlookError.localizedDescription, privacy: .public)); trying Microsoft Graph")
            let body: [String: Any] = ["schedules": emails, "startTime": time(start, "dateTime", "timeZone"),
                                       "endTime": time(end, "dateTime", "timeZone"), "availabilityViewInterval": slotMinutes]
            do {
                return try await client.json(.graph, method: "POST", url: "https://graph.microsoft.com/v1.0/me/calendar/getSchedule", body: body, headers: headers)
            } catch {
                Self.log.error("Graph free/busy failed (\(error.localizedDescription, privacy: .public))")
                throw outlookError
            }
        }
    }

    func reschedule(eventID: String, start: Date, end: Date) async throws {
        let url = "\(client.host)/api/v2.0/me/events/\(M365Client.escape(eventID))"
        let body: [String: Any] = ["Start": ["DateTime": Self.utcPlain(start), "TimeZone": "UTC"],
                                   "End": ["DateTime": Self.utcPlain(end), "TimeZone": "UTC"]]
        _ = try await client.json(.outlook, method: "PATCH", url: url, body: body)
    }

    func create(_ meeting: NewMeeting) async throws {
        // Asking for a Teams link needs the newer version of the API; plain events use the stable one.
        let version = meeting.isTeamsMeeting ? "beta" : "v2.0"
        _ = try await client.json(.outlook, method: "POST", url: "\(client.host)/api/\(version)/me/events", body: Self.payload(meeting))
    }

    func update(eventID: String, changes: MeetingChanges) async throws {
        guard !changes.isEmpty else { return }
        let url = "\(client.host)/api/v2.0/me/events/\(M365Client.escape(eventID))"
        _ = try await client.json(.outlook, method: "PATCH", url: url, body: Self.payload(changes))
    }

    static func payload(_ changes: MeetingChanges) -> [String: Any] {
        var payload: [String: Any] = [:]
        if let subject = changes.subject { payload["Subject"] = subject }
        if let location = changes.location { payload["Location"] = ["DisplayName": location] }
        if let start = changes.start { payload["Start"] = ["DateTime": utcPlain(start), "TimeZone": "UTC"] }
        if let end = changes.end { payload["End"] = ["DateTime": utcPlain(end), "TimeZone": "UTC"] }
        if let attendees = changes.attendees {
            payload["Attendees"] = attendees.compactMap { attendee -> [String: Any]? in
                guard let email = attendee.email else { return nil }
                return ["EmailAddress": ["Address": email, "Name": attendee.name], "Type": attendee.type]
            }
        }
        if let notes = changes.notesHTML { payload["Body"] = ["ContentType": "HTML", "Content": notes] }
        return payload
    }

    func cancel(eventID: String, comment: String) async throws {
        // Cancelling with a message is only in the newer version of the API.
        let url = "\(client.host)/api/beta/me/events/\(M365Client.escape(eventID))/cancel"
        _ = try await client.json(.outlook, method: "POST", url: url, body: ["Comment": comment])
    }

    func delete(eventID: String) async throws {
        let url = "\(client.host)/api/v2.0/me/events/\(M365Client.escape(eventID))"
        _ = try await client.json(.outlook, method: "DELETE", url: url)
    }

    func proposeNewTime(eventID: String, start: Date, end: Date, response: MeetingResponse, comment: String) async throws {
        // Suggesting a time goes with a tentative answer or a decline, never an acceptance.
        let action = response == .decline ? MeetingResponse.decline.action : MeetingResponse.tentative.action
        let url = "\(client.host)/api/beta/me/events/\(M365Client.escape(eventID))/\(action)"
        let body: [String: Any] = [
            "Comment": comment, "SendResponse": true,
            "ProposedNewTime": ["Start": ["DateTime": Self.utcPlain(start), "TimeZone": "UTC"],
                                "End": ["DateTime": Self.utcPlain(end), "TimeZone": "UTC"]],
        ]
        _ = try await client.json(.outlook, method: "POST", url: url, body: body)
    }

    func forward(eventID: String, to recipients: [Recipient], comment: String) async throws {
        let url = "\(client.host)/api/beta/me/events/\(M365Client.escape(eventID))/forward"
        let body: [String: Any] = ["Comment": comment,
                                   "ToRecipients": recipients.map { ["EmailAddress": ["Address": $0.email, "Name": $0.label]] }]
        _ = try await client.json(.outlook, method: "POST", url: url, body: body)
    }

    func rooms() async throws -> [Recipient] {
        // Rooms come grouped into lists (usually by building) and in pages; gather them all, up to a sensible limit.
        var found: [String: Recipient] = [:]
        func collect(_ start: String) async throws {
            var url: String? = start
            var pages = 0
            while let next = url, pages < 10, found.count < 2000 {
                let json = try await client.json(.outlook, url: next)
                for room in json["value"].array {
                    if let address = room["Address"].string { found[address.lowercased()] = Recipient(name: room["Name"].string ?? "", email: address) }
                }
                url = json["@odata.nextLink"].string
                pages += 1
            }
        }
        try await collect("\(client.host)/api/beta/me/findrooms")
        if let lists = try? await client.json(.outlook, url: "\(client.host)/api/beta/me/findroomlists") {
            for list in lists["value"].array.prefix(40) {
                guard let address = list["Address"].string else { continue }
                try? await collect("\(client.host)/api/beta/me/findrooms(roomlist='\(M365Client.escape(address).replacingOccurrences(of: "%40", with: "@"))')")
            }
        }
        return found.values.sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
    }

    func workingHours() async throws -> WorkingHours {
        Self.workingHours(try await client.json(.outlook, url: "\(client.host)/api/v2.0/me/mailboxsettings"))
    }

    static func workingHours(_ json: JSON) -> WorkingHours {
        let settings = json["WorkingHours"]
        var hours = WorkingHours()
        func minutes(_ text: String?) -> Int? {
            let parts = (text ?? "").split(separator: ":").compactMap { Int($0.prefix(2)) }
            return parts.count >= 2 ? parts[0] * 60 + parts[1] : nil
        }
        if let start = minutes(settings["StartTime"].string), let end = minutes(settings["EndTime"].string), end > start {
            hours.start = start
            hours.end = end
        }
        let names = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
        let days = Set(settings["DaysOfWeek"].array.compactMap { $0.string.flatMap { names.firstIndex(of: $0.lowercased()) }.map { $0 + 1 } })
        if !days.isEmpty { hours.days = days }
        return hours
    }

    func events(of email: String, from start: Date, to end: Date) async throws -> [CalendarEvent] {
        let url = "\(client.host)/api/v2.0/users/\(M365Client.escape(email).replacingOccurrences(of: "%40", with: "@"))/calendarview?startDateTime=\(Self.utc(start))&endDateTime=\(Self.utc(end))&$top=100&$orderby=Start/DateTime&$select=\(Self.select)"
        return try await client.json(.outlook, url: url)["value"].array.compactMap(Self.event)
    }

    private static let localFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f
    }()

    static func recurrencePayload(_ recurrence: Recurrence, start: Date, calendar: Calendar) -> [String: Any] {
        let days = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        let weekday = days[calendar.component(.weekday, from: start) - 1]
        let pattern: [String: Any]
        switch recurrence.frequency {
        case .daily: pattern = ["Type": "Daily", "Interval": 1]
        case .weekdays: pattern = ["Type": "Weekly", "Interval": 1, "DaysOfWeek": Array(days[1...5]), "FirstDayOfWeek": "Sunday"]
        case .weekly: pattern = ["Type": "Weekly", "Interval": 1, "DaysOfWeek": [weekday], "FirstDayOfWeek": "Sunday"]
        case .everyTwoWeeks: pattern = ["Type": "Weekly", "Interval": 2, "DaysOfWeek": [weekday], "FirstDayOfWeek": "Sunday"]
        case .monthly: pattern = ["Type": "AbsoluteMonthly", "Interval": 1, "DayOfMonth": calendar.component(.day, from: start)]
        }
        func day(_ date: Date) -> String {
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        }
        var range: [String: Any] = ["StartDate": day(start), "RecurrenceTimeZone": calendar.timeZone.identifier]
        switch recurrence.end {
        case .never: range["Type"] = "NoEnd"
        case .after(let count):
            range["Type"] = "Numbered"
            range["NumberOfOccurrences"] = max(1, count)
        case .on(let date):
            range["Type"] = "EndDate"
            range["EndDate"] = day(date)
        }
        return ["Pattern": pattern, "Range": range]
    }

    static func payload(_ meeting: NewMeeting, calendar: Calendar = .current) -> [String: Any] {
        func attendees(_ people: [Recipient], _ type: String) -> [[String: Any]] {
            people.map { ["EmailAddress": ["Address": $0.email, "Name": $0.label], "Type": type] }
        }
        // All-day and repeating meetings are anchored to your own time zone, so they stay on the
        // right day and don't drift when the clocks change. One-off timed meetings use UTC.
        let usesLocalTime = meeting.isAllDay || meeting.recurrence != nil
        var start = meeting.start, end = meeting.end
        if meeting.isAllDay {
            start = calendar.startOfDay(for: meeting.start)
            let lastDay = calendar.startOfDay(for: max(meeting.end.addingTimeInterval(-1), start))
            end = calendar.date(byAdding: .day, value: 1, to: lastDay) ?? start.addingTimeInterval(86_400)
        }
        func time(_ date: Date) -> [String: Any] {
            guard usesLocalTime else { return ["DateTime": utcPlain(date), "TimeZone": "UTC"] }
            let formatter = localFormatter
            formatter.timeZone = calendar.timeZone
            return ["DateTime": formatter.string(from: date), "TimeZone": calendar.timeZone.identifier]
        }
        var payload: [String: Any] = [
            "Subject": meeting.subject,
            "Start": time(start),
            "End": time(end),
            "Body": ["ContentType": meeting.notesAreHTML ? "HTML" : "Text", "Content": meeting.notes],
            "Attendees": attendees(meeting.required, "Required") + attendees(meeting.optional, "Optional") + attendees(meeting.rooms, "Resource"),
        ]
        let place = meeting.location.isEmpty ? meeting.rooms.map(\.label).joined(separator: "; ") : meeting.location
        if !place.isEmpty { payload["Location"] = ["DisplayName": place] }
        if meeting.isAllDay { payload["IsAllDay"] = true }
        if let showAs = meeting.showAs { payload["ShowAs"] = showAs }
        if let recurrence = meeting.recurrence {
            payload["Recurrence"] = recurrencePayload(recurrence, start: start, calendar: calendar)
        }
        if meeting.isTeamsMeeting {
            payload["IsOnlineMeeting"] = true
            payload["OnlineMeetingProvider"] = "TeamsForBusiness"
        }
        return payload
    }

    /// Turns a getSchedule response (in either service's spelling) into one status per slot per person.
    static func freeBusy(_ json: JSON, start: Date, slots: Int, slotMinutes: Int, ignoring: DateInterval?) -> [String: [BusyStatus]] {
        func field(_ node: JSON, _ name: String) -> JSON {
            let lower = node[name]
            return lower.exists ? lower : node[name.prefix(1).uppercased() + name.dropFirst()]
        }
        var result: [String: [BusyStatus]] = [:]
        let slotLength = Double(slotMinutes * 60)
        for schedule in json["value"].array {
            guard let id = field(schedule, "scheduleId").string?.lowercased() else { continue }
            let view = field(schedule, "availabilityView").string
            let items = field(schedule, "scheduleItems")
            if field(schedule, "error").exists, view == nil, !items.exists {
                result[id] = Array(repeating: .unknown, count: slots)
                continue
            }
            var statuses = Array(repeating: BusyStatus.free, count: slots)
            if items.exists {
                // Built from the individual items so the meeting being moved can be left out.
                for item in items.array {
                    guard let from = date(field(field(item, "start"), "dateTime").string, allDay: false),
                          let to = date(field(field(item, "end"), "dateTime").string, allDay: false), to > from else { continue }
                    if let ignoring, abs(from.timeIntervalSince(ignoring.start)) < 1, abs(to.timeIntervalSince(ignoring.end)) < 1 { continue }
                    let status = BusyStatus(field(item, "status").string ?? "busy")
                    let first = max(0, Int((from.timeIntervalSince(start) / slotLength).rounded(.down)))
                    let last = min(slots - 1, Int((to.addingTimeInterval(-1).timeIntervalSince(start) / slotLength).rounded(.down)))
                    guard first <= last else { continue }
                    for index in first...last where status.rawValue > statuses[index].rawValue { statuses[index] = status }
                }
            } else if let view {
                for (index, code) in view.prefix(slots).enumerated() { statuses[index] = BusyStatus(String(code)) }
            }
            result[id] = statuses
        }
        return result
    }

    // MARK: Mapping

    static func event(_ e: JSON) -> CalendarEvent? {
        let isAllDay = e["IsAllDay"].bool ?? false
        guard let start = date(e["Start"]["DateTime"].string, allDay: isAllDay),
              let end = date(e["End"]["DateTime"].string, allDay: isAllDay) else { return nil }
        let preview = e["BodyPreview"].string
        let location = e["Location"]["DisplayName"].string?.trimmingCharacters(in: .whitespacesAndNewlines)
        let type = e["Type"].string
        return CalendarEvent(
            id: e["Id"].string ?? UUID().uuidString,
            subject: e["Subject"].string ?? "(No title)",
            start: start,
            end: end,
            isAllDay: isAllDay,
            isCancelled: e["IsCancelled"].bool ?? false,
            showAs: e["ShowAs"].string ?? "Busy",
            response: e["ResponseStatus"]["Response"].string ?? "None",
            location: location?.isEmpty == false ? location : nil,
            organizer: e["Organizer"]["EmailAddress"]["Name"].string,
            organizerEmail: e["Organizer"]["EmailAddress"]["Address"].string,
            isOrganizer: e["IsOrganizer"].bool ?? false,
            isRecurring: type == "Occurrence" || type == "Exception" || e["SeriesMasterId"].string != nil,
            categories: e["Categories"].array.compactMap(\.string),
            joinURL: joinURL(e) ?? MeetingLink.find(in: location) ?? MeetingLink.find(in: preview),
            webLink: e["WebLink"].string.flatMap { URL(string: $0) },
            preview: preview,
            seriesMasterID: e["SeriesMasterId"].string)
    }

    static func detail(_ e: JSON, fallbackJoinURL: URL?) -> EventDetail {
        let body = tidy(e["Body"]["Content"].string ?? "")
        let attendees = e["Attendees"].array.compactMap { a -> Attendee? in
            let email = a["EmailAddress"]["Address"].string
            guard let name = a["EmailAddress"]["Name"].string ?? email else { return nil }
            return Attendee(name: name, email: email, type: a["Type"].string ?? "Required", response: a["Status"]["Response"].string ?? "None")
        }
        return EventDetail(
            body: body,
            attendees: attendees,
            joinURL: joinURL(e) ?? fallbackJoinURL ?? MeetingLink.find(in: body),
            responseRequested: e["ResponseRequested"].bool ?? true,
            response: e["ResponseStatus"]["Response"].string ?? "None",
            conferenceID: e["OnlineMeeting"]["ConferenceId"].string,
            tollNumber: e["OnlineMeeting"]["TollNumber"].string)
    }

    private static func joinURL(_ e: JSON) -> URL? {
        guard let link = e["OnlineMeeting"]["JoinUrl"].string ?? e["OnlineMeetingUrl"].string,
              let url = URL(string: link), url.scheme?.lowercased() == "https" else { return nil }
        return url
    }

    /// Plain-text bodies arrive with runs of blank lines and trailing spaces; calm them down.
    static func tidy(_ text: String) -> String {
        var lines: [String] = []
        var blank = 0
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            blank = line.isEmpty ? blank + 1 : 0
            if blank <= 1 { lines.append(line) }
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Dates

    private static let utcFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f
    }()

    static func utc(_ date: Date) -> String { utcFormatter.string(from: date) + "Z" }
    /// UTC without the zone suffix, for fields that carry the zone separately.
    static func utcPlain(_ date: Date) -> String { utcFormatter.string(from: date) }

    /// Outlook returns UTC wall-clock times such as "2026-05-04T09:00:00.0000000".
    static func date(_ text: String?, allDay: Bool, calendar: Calendar = .current) -> Date? {
        guard let text, text.count >= 19, let utc = utcFormatter.date(from: String(text.prefix(19))) else { return nil }
        guard allDay else { return utc }
        // All-day events are midnight-to-midnight in the zone they were created in. Show them on
        // the calendar day that names, rather than letting a zone difference split them over two.
        if text.prefix(19).hasSuffix("T00:00:00") {
            var utcCalendar = Calendar(identifier: .gregorian)
            utcCalendar.timeZone = TimeZone(identifier: "UTC")!
            let parts = utcCalendar.dateComponents([.year, .month, .day], from: utc)
            return calendar.date(from: parts)
        }
        let nearest = utc.addingTimeInterval(12 * 3600)
        return calendar.startOfDay(for: nearest)
    }
}
