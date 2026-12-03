import Foundation

/// Fictional data shown with `--demo`, for screenshots and for working on the UI without signing in.
final class DemoCalendarSource: CalendarSource {
    private var responses: [String: String] = [:]
    private var moved: [String: DateInterval] = [:]
    private var created: [CalendarEvent] = []
    private var removed: Set<String> = []
    private var renamed: [String: MeetingChanges] = [:]

    func load(from start: Date, to end: Date) async throws -> CalendarData {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        var events: [CalendarEvent] = []

        func at(_ day: Date, _ hour: Int, _ minute: Int) -> Date {
            calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
        }
        func add(_ day: Date, _ from: (Int, Int), _ to: (Int, Int), _ subject: String, _ change: (inout CalendarEvent) -> Void = { _ in }) {
            var event = CalendarEvent(id: "\(subject)-\(Int(day.timeIntervalSince1970))", subject: subject,
                                      start: at(day, from.0, from.1), end: at(day, to.0, to.1))
            event.response = "Accepted"
            event.webLink = URL(string: "https://outlook.office.com/calendar/")
            change(&event)
            if let overridden = responses[event.id] { event.response = overridden }
            if let interval = moved[event.id] { event.start = interval.start; event.end = interval.end }
            if let changes = renamed[event.id] {
                event.subject = changes.subject ?? event.subject
                event.location = changes.location ?? event.location
            }
            if removed.contains(event.id) { return }
            events.append(event)
        }

        var day = start
        while day < end {
            defer { day = calendar.date(byAdding: .day, value: 1, to: day) ?? end }
            let weekday = calendar.component(.weekday, from: day)
            if weekday == 1 || weekday == 7 { continue }
            add(day, (9, 0), (10, 0), "Design review") {
                $0.location = "Zoom"; $0.organizer = "Avery Lee"; $0.organizerEmail = "avery@example.com"
                $0.joinURL = URL(string: "https://example.zoom.us/j/123456789"); $0.categories = ["Green"]; $0.isRecurring = true
                $0.preview = "Walk through the new onboarding flow and agree on the open questions."
            }
            add(day, (10, 0), (10, 30), "Team standup") {
                $0.location = "Microsoft Teams Meeting"; $0.organizer = "Chris Park"; $0.organizerEmail = "chris@example.com"
                $0.joinURL = URL(string: "https://teams.microsoft.com/l/meetup-join/demo"); $0.categories = ["Olive"]; $0.isRecurring = true
            }
            add(day, (11, 0), (12, 0), "Lunch with a friend") {
                $0.location = "Sunrise Bagels"; $0.categories = ["Green"]; $0.isOrganizer = true; $0.response = "Organizer"
            }
            add(day, (12, 30), (13, 0), "Sync with Morgan") {
                $0.location = "Microsoft Teams Meeting"; $0.organizer = "Morgan Diaz"; $0.organizerEmail = "morgan@example.com"
                $0.joinURL = URL(string: "https://teams.microsoft.com/l/meetup-join/demo2")
            }
            add(day, (12, 30), (13, 0), "Following up on the roadmap") {
                $0.organizer = "Sam Rivera"; $0.organizerEmail = "sam@example.com"; $0.categories = ["Red"]
                $0.showAs = "Tentative"; $0.response = "NotResponded"
            }
            add(day, (14, 0), (15, 0), "Quarterly planning: customer feedback and roadmap workshop") {
                $0.location = "Conference Room 4"; $0.organizer = "Taylor Brooks"; $0.organizerEmail = "taylor@example.com"
                $0.joinURL = URL(string: "https://teams.microsoft.com/l/meetup-join/demo3")
            }
            add(day, (16, 0), (16, 45), "1:1") {
                $0.location = "Microsoft Teams Meeting"; $0.organizer = "Chris Park"; $0.organizerEmail = "chris@example.com"
                $0.joinURL = URL(string: "https://teams.microsoft.com/l/meetup-join/demo4"); $0.categories = ["Purple"]; $0.isRecurring = true
            }
        }

        if let holiday = calendar.date(byAdding: .day, value: 2, to: today), holiday >= start, holiday < end {
            var event = CalendarEvent(id: "holiday", subject: "Company holiday", start: holiday,
                                      end: calendar.date(byAdding: .day, value: 1, to: holiday) ?? holiday)
            event.isAllDay = true; event.showAs = "Free"; event.categories = ["Orange"]; event.isOrganizer = true
            events.append(event)
        }
        events += created.filter { $0.start < end && $0.end > start && !removed.contains($0.id) }
        let categories = ["green": "Preset19", "olive": "Preset21", "plum": "Preset24", "red": "Preset15", "purple": "Preset8", "orange": "Preset2"]
        return CalendarData(events: events.sorted { $0.start < $1.start }, categories: categories)
    }

    func detail(for event: CalendarEvent) async throws -> EventDetail {
        try? await Task.sleep(for: .milliseconds(150))
        let people = DemoPeopleSource.people
        var attendees = people.prefix(6).map { Attendee(name: $0.name, email: $0.email, type: "Required", response: "Accepted") }
        if attendees.count > 4 {
            attendees[2].response = "TentativelyAccepted"
            attendees[3].response = "None"
            attendees[4].type = "Optional"
            attendees[5].type = "Optional"
            attendees[5].response = "Declined"
        }
        if event.isOrganizer && event.joinURL == nil { attendees = [] }
        let body = """
        \(event.preview ?? "Agenda")

        1. Review what shipped last week
        2. Open questions
        3. Next steps and owners

        Notes: https://example.com/notes
        """
        return EventDetail(body: body, attendees: attendees, joinURL: event.joinURL, responseRequested: true,
                           response: responses[event.id] ?? event.response,
                           conferenceID: event.joinURL == nil ? nil : "123 456 789", tollNumber: event.joinURL == nil ? nil : "+1 555 0100")
    }

    func respond(toEventID eventID: String, with response: MeetingResponse, comment: String, notifyOrganizer: Bool) async throws {
        try? await Task.sleep(for: .milliseconds(200))
        responses[eventID] = response.status
    }
}

extension DemoCalendarSource {
    func freeBusy(for emails: [String], from start: Date, to end: Date, slotMinutes: Int, ignoring: DateInterval?) async throws -> FreeBusy {
        try? await Task.sleep(for: .milliseconds(250))
        let slots = max(1, Int(end.timeIntervalSince(start)) / (slotMinutes * 60))
        var result = FreeBusy(start: start, slotMinutes: slotMinutes, people: [:])
        for email in emails {
            // A made-up but repeatable day for each person.
            var seed = email.utf8.reduce(UInt32(7)) { $0 &* 31 &+ UInt32($1) }
            var statuses: [BusyStatus] = []
            while statuses.count < slots {
                seed = seed &* 1_103_515_245 &+ 12_345
                let roll = (seed >> 16) % 10
                let status: BusyStatus = roll < 5 ? .free : roll < 8 ? .busy : roll < 9 ? .tentative : .outOfOffice
                statuses += Array(repeating: status, count: status == .free ? 2 : Int((seed >> 8) % 3) + 1)
            }
            result.people[email.lowercased()] = email.hasSuffix("@partner.example") ? Array(repeating: .unknown, count: slots) : Array(statuses.prefix(slots))
        }
        return result
    }

    func reschedule(eventID: String, start: Date, end: Date) async throws {
        try? await Task.sleep(for: .milliseconds(300))
        moved[eventID] = DateInterval(start: start, end: end)
    }

    func update(eventID: String, changes: MeetingChanges) async throws {
        try? await Task.sleep(for: .milliseconds(300))
        renamed[eventID] = changes
        if let start = changes.start, let end = changes.end { moved[eventID] = DateInterval(start: start, end: end) }
    }

    func cancel(eventID: String, comment: String) async throws {
        try? await Task.sleep(for: .milliseconds(300))
        removed.insert(eventID)
    }

    func delete(eventID: String) async throws { removed.insert(eventID) }

    func forward(eventID: String, to recipients: [Recipient], comment: String) async throws {
        try? await Task.sleep(for: .milliseconds(300))
    }

    func workingHours() async throws -> WorkingHours { WorkingHours() }

    func events(of email: String, from start: Date, to end: Date) async throws -> [CalendarEvent] {
        try await load(from: start, to: end).events.filter { !$0.isAllDay }.enumerated().compactMap { index, event in
            (index + email.count).isMultiple(of: 2) ? event : nil
        }
    }

    func rooms() async throws -> [Recipient] {
        ["Conference Room 4", "Focus Room A", "Boardroom"].map { Recipient(name: $0, email: $0.lowercased().replacingOccurrences(of: " ", with: "") + "@example.com") }
    }

    func proposeNewTime(eventID: String, start: Date, end: Date, response: MeetingResponse, comment: String) async throws {
        try? await Task.sleep(for: .milliseconds(300))
        responses[eventID] = response == .decline ? MeetingResponse.decline.status : MeetingResponse.tentative.status
    }

    func create(_ meeting: NewMeeting) async throws {
        try? await Task.sleep(for: .milliseconds(300))
        var event = CalendarEvent(id: UUID().uuidString, subject: meeting.subject, start: meeting.start, end: meeting.end)
        event.isOrganizer = true
        event.response = "Organizer"
        event.isAllDay = meeting.isAllDay
        event.isRecurring = meeting.recurrence != nil
        event.location = meeting.isTeamsMeeting ? "Microsoft Teams Meeting" : (meeting.location.isEmpty ? nil : meeting.location)
        event.joinURL = meeting.isTeamsMeeting ? URL(string: "https://teams.microsoft.com/l/meetup-join/new") : nil
        created.append(event)
    }
}

final class DemoPeopleSource: PeopleSource {
    private static let managerOf = ["avery": "dana", "chris": "avery", "you": "chris", "morgan": "you", "sam": "you",
                                    "riley": "you", "taylor": "chris", "jamie": "chris", "casey": "avery"]

    static let people: [Person] = {
        func person(_ id: String, _ name: String, _ title: String, _ department: String) -> Person {
            Person(directoryID: id, name: name, email: "\(id)@example.com", upn: "\(id)@example.com", title: title,
                   department: department, office: "Building 42", company: "Contoso", place: "Redmond, WA", phones: ["+1 555 0100"])
        }
        return [
            person("dana", "Dana Whitfield", "Chief Executive Officer", "Office of the CEO"),
            person("avery", "Avery Lee", "Corporate Vice President", "Developer Division"),
            person("chris", "Chris Park", "Partner Director of Product", "Developer Division"),
            person("you", "Jordan Smith", "Principal Product Manager", "Developer Tools"),
            person("morgan", "Morgan Diaz", "Senior Software Engineer", "Developer Tools"),
            person("sam", "Sam Rivera", "Software Engineer II", "Developer Tools"),
            person("riley", "Riley Chen", "Senior Designer", "Developer Tools"),
            person("taylor", "Taylor Brooks", "Principal Product Manager", "Developer Tools"),
            person("jamie", "Jamie Fox", "Product Manager", "Developer Tools"),
            person("casey", "Casey Morgan", "Director of Engineering", "Developer Division"),
        ]
    }()

    private func find(_ key: String) -> Person? {
        let k = key.lowercased()
        return Self.people.first { $0.directoryID == k || $0.email?.lowercased() == k }
    }

    func search(_ query: String, size: Int) async throws -> [Person] {
        Self.people.filter { $0.directoryID != "you" && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)) }
    }

    func recent(excluding myEmail: String) async throws -> [Person] {
        ["morgan", "taylor", "sam"].compactMap(find)
    }

    func org(for key: String) async throws -> OrgView {
        guard let person = find(key == "me" ? "you" : key), let id = person.directoryID else { throw PersonNotFound() }
        var managers: [Person] = []
        var current = Self.managerOf[id]
        while let managerID = current, let manager = find(managerID) {
            managers.insert(manager, at: 0)
            current = Self.managerOf[managerID]
        }
        func reports(of managerID: String) -> [Person] {
            Self.people.filter { $0.directoryID.flatMap { Self.managerOf[$0] } == managerID }
        }
        let peers = Self.managerOf[id].map { reports(of: $0).filter { $0.directoryID != id } } ?? []
        return OrgView(person: person, managers: managers, peers: peers, reports: reports(of: id))
    }

    func photo(for email: String) async -> Data? { nil }

    func presence(for directoryIDs: [String]) async throws -> [String: Presence] {
        let samples: [Presence] = [.init(availability: .available), .init(availability: .busy, activity: "InAMeeting"), .init(availability: .away),
                                   .init(availability: .doNotDisturb, activity: "Presenting"), .init(availability: .offline)]
        return Dictionary(uniqueKeysWithValues: directoryIDs.map { ($0.lowercased(), samples[$0.count % samples.count]) })
    }
    func reset() {}
}
