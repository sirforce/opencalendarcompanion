import AppKit
import Testing
@testable import OpenCompanion

@MainActor
struct MeetingLinkTests {
    @Test(arguments: [
        "https://zoom.us/j/123",
        "https://company.zoom.us/j/123",
        "https://webex.com/meet/room",
        "https://company.webex.com/meet/room",
        "https://gotomeeting.com/join/123",
        "https://app.gotomeeting.com/join/123",
        "https://chime.aws/123",
        "https://teams.microsoft.com/l/meetup-join/19%3ameeting_abc/0?context=x",
        "https://meet.google.com/abc-defg-hij",
    ])
    func recognizesSupportedMeetingHosts(url: String) {
        #expect(MeetingLink.find(in: "Join: \(url).")?.absoluteString == url)
    }

    @Test(arguments: [
        "https://attackerzoom.us/j/123",
        "https://attackerwebex.com/meet/room",
        "https://attackergotomeeting.com/join/123",
        "https://attackerchime.aws/123",
        "https://zoom.us.attacker.com/j/123",
        "https://zoomgov.us/j/123",
    ])
    func rejectsLookalikeHosts(url: String) {
        #expect(MeetingLink.find(in: url) == nil)
    }

    @Test func opensTeamsAndZoomInTheirApps() throws {
        let teams = try #require(URL(string: "https://teams.microsoft.com/l/meetup-join/abc?context=1"))
        #expect(MeetingLink.nativeURL(for: teams, canOpen: { _ in true })?.absoluteString == "msteams://teams.microsoft.com/l/meetup-join/abc?context=1")
        #expect(MeetingLink.nativeURL(for: teams, canOpen: { _ in false }) == nil)

        let zoom = try #require(URL(string: "https://company.zoom.us/j/123456789?pwd=secret&from=addon"))
        #expect(MeetingLink.nativeURL(for: zoom, canOpen: { _ in true })?.absoluteString == "zoommtg://company.zoom.us/join?action=join&confno=123456789&pwd=secret")

        let personalRoom = try #require(URL(string: "https://zoom.us/my/someone"))
        #expect(MeetingLink.nativeURL(for: personalRoom, canOpen: { _ in true }) == nil)
        let other = try #require(URL(string: "https://meet.google.com/abc"))
        #expect(MeetingLink.nativeURL(for: other, canOpen: { _ in true }) == nil)
    }

    @Test func namesProviders() throws {
        #expect(MeetingLink.provider(for: try #require(URL(string: "https://teams.microsoft.com/meet/1"))) == .teams)
        #expect(MeetingLink.provider(for: try #require(URL(string: "https://x.zoom.us/j/1"))) == .zoom)
        #expect(MeetingLink.provider(for: try #require(URL(string: "https://example.com/zoom.us"))) == .other)
    }
}

@MainActor
struct TokenTests {
    /// An unsigned token with the given claims, shaped like a real one.
    static func token(_ claims: [String: Any]) throws -> String {
        func part(_ object: [String: Any]) throws -> String {
            try JSONSerialization.data(withJSONObject: object).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        return try "\(part(["alg": "none"])).\(part(claims)).sig"
    }

    @Test func readsClaims() throws {
        let bearer = "Bearer " + (try Self.token(["exp": 1_900_000_000, "aud": "https://outlook.office.com", "upn": "me@example.com"]))
        #expect(JWT.expiry(bearer) == Date(timeIntervalSince1970: 1_900_000_000))
        #expect(JWT.audience(bearer) == "https://outlook.office.com")
        #expect(JWT.account(bearer) == "me@example.com")
        #expect(JWT.expiry("Bearer not-a-token") == nil)
    }

    @Test func normalizesAuthorizationHeaders() {
        #expect(TokenClassifier.bearer("Bearer abc") == "Bearer abc")
        #expect(TokenClassifier.bearer("bearer abc") == "Bearer abc")
        #expect(TokenClassifier.bearer("abc") == "Bearer abc")
        #expect(TokenClassifier.bearer("MSAuth1.0 usertoken=\"abc\", type=\"MSACT\"") == nil)
        #expect(TokenClassifier.bearer("  ") == nil)
    }

    @Test func classifiesByAudienceThenByRequest() throws {
        let graph = "Bearer " + (try Self.token(["aud": "https://graph.microsoft.com"]))
        let outlook = "Bearer " + (try Self.token(["aud": "https://outlook.office.com/"]))
        let other = "Bearer " + (try Self.token(["aud": "https://substrate.office.com"]))
        let service = URL(string: "https://outlook.office.com/owa/service.svc?action=x")
        // The audience wins even when the token was seen on another service's request.
        #expect(TokenClassifier.resource(forRequest: service, bearer: graph) == .graph)
        #expect(TokenClassifier.resource(forRequest: URL(string: "https://example.com/x"), bearer: outlook) == .outlook)
        #expect(TokenClassifier.resource(forRequest: service, bearer: other) == .outlook)
        #expect(TokenClassifier.resource(forRequest: URL(string: "https://graph.microsoft.com/v1.0/me"), bearer: "Bearer opaque") == .graph)
        #expect(TokenClassifier.resource(forRequest: URL(string: "https://outlook.office.com/search/api/v1/suggestions"), bearer: "Bearer opaque") == .outlook)
        #expect(TokenClassifier.resource(forRequest: URL(string: "https://outlook.office.com/other"), bearer: "Bearer opaque") == nil)
    }

    @Test func trustsOnlyOutlookHosts() {
        #expect(TokenClassifier.isOutlookHost("outlook.office.com"))
        #expect(TokenClassifier.isOutlookHost("outlook.cloud.microsoft"))
        #expect(!TokenClassifier.isOutlookHost("login.microsoftonline.com"))
        #expect(!TokenClassifier.isOutlookHost("outlook.office.com.attacker.example"))
        #expect(!TokenClassifier.isOutlookHost("fakeoutlook.office.com.example"))
    }
}

@MainActor
struct CalendarParsingTests {
    static func json(_ text: String) throws -> JSON { try JSON(data: Data(text.utf8)) }

    @Test func mapsAnEvent() throws {
        let event = try #require(OutlookCalendarService.event(try Self.json("""
        {"Id":"AAA=","Subject":"Standup","Start":{"DateTime":"2026-05-04T16:00:00.0000000","TimeZone":"UTC"},
         "End":{"DateTime":"2026-05-04T16:30:00.0000000","TimeZone":"UTC"},"IsAllDay":false,"IsCancelled":false,
         "ShowAs":"Tentative","ResponseStatus":{"Response":"NotResponded"},"Location":{"DisplayName":" Room 1 "},
         "Organizer":{"EmailAddress":{"Name":"Avery","Address":"avery@example.com"}},"IsOrganizer":false,
         "Type":"Occurrence","Categories":["Work","Other"],"OnlineMeeting":{"JoinUrl":"https://teams.microsoft.com/l/meetup-join/x"},
         "WebLink":"https://outlook.office.com/owa/?itemid=1","BodyPreview":"hello"}
        """)))
        #expect(event.subject == "Standup")
        #expect(event.start == Date(timeIntervalSince1970: 1_777_910_400))
        #expect(event.end.timeIntervalSince(event.start) == 1800)
        #expect(event.location == "Room 1")
        #expect(event.isRecurring && event.isTentative && !event.isDeclined)
        #expect(event.category == "Work")
        #expect(event.joinURL?.absoluteString == "https://teams.microsoft.com/l/meetup-join/x")
        #expect(event.organizerEmail == "avery@example.com")
    }

    @Test func findsJoinLinksInLocationAndPreview() throws {
        let event = try #require(OutlookCalendarService.event(try Self.json("""
        {"Subject":null,"Start":{"DateTime":"2026-05-04T16:00:00"},"End":{"DateTime":"2026-05-04T17:00:00"},
         "Location":{"DisplayName":""},"OnlineMeeting":null,"BodyPreview":"Join at https://company.zoom.us/j/99?pwd=a."}
        """)))
        #expect(event.subject == "(No title)")
        #expect(event.location == nil)
        #expect(event.joinURL?.absoluteString == "https://company.zoom.us/j/99?pwd=a")
    }

    @Test func skipsEventsWithoutDates() throws {
        #expect(OutlookCalendarService.event(try Self.json(#"{"Subject":"x"}"#)) == nil)
    }

    @Test func keepsAllDayEventsOnTheirOwnDay() throws {
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let expected = try #require(newYork.date(from: DateComponents(year: 2026, month: 5, day: 4)))
        // Midnight "floating" and midnight in the user's own zone both mean May 4.
        #expect(OutlookCalendarService.date("2026-05-04T00:00:00.0000000", allDay: true, calendar: newYork) == expected)
        #expect(OutlookCalendarService.date("2026-05-04T04:00:00.0000000", allDay: true, calendar: newYork) == expected)
        // Timed events are plain UTC.
        #expect(OutlookCalendarService.date("2026-05-04T04:00:00.0000000", allDay: false, calendar: newYork) == expected)
    }

    @Test func readsAttendeesAndBody() throws {
        let detail = OutlookCalendarService.detail(try Self.json("""
        {"Body":{"ContentType":"Text","Content":"Line one  \\r\\n\\r\\n\\r\\n\\r\\nLine two\\r\\n"},"ResponseRequested":false,
         "ResponseStatus":{"Response":"Accepted"},
         "Attendees":[{"Type":"Required","Status":{"Response":"Declined"},"EmailAddress":{"Name":"Sam","Address":"sam@example.com"}},
                      {"Type":"Optional","EmailAddress":{"Address":"only@example.com"}},{"Type":"Required"}]}
        """), fallbackJoinURL: nil)
        #expect(detail.body == "Line one\n\nLine two")
        #expect(detail.attendees.map(\.name) == ["Sam", "only@example.com"])
        #expect(detail.attendees.first?.response == "Declined")
        #expect(detail.attendees.last?.response == "None")
        #expect(!detail.responseRequested)
        #expect(detail.response == "Accepted")
    }

    @Test func allDayEventsDoNotSpillIntoTheNextDay() {
        let day = Date(timeIntervalSince1970: 1_777_910_400).startOfDay
        var allDay = CalendarEvent(id: "a", subject: "Holiday", start: day, end: day.adding(days: 1))
        allDay.isAllDay = true
        #expect(CalendarStore.events([allDay], on: day).count == 1)
        #expect(CalendarStore.events([allDay], on: day.adding(days: 1)).isEmpty)
        #expect(CalendarStore.events([allDay], on: day.adding(days: -1)).isEmpty)
    }
}

@MainActor
struct TimelineLayoutTests {
    @Test func packsOverlapsSideBySide() {
        // A long meeting, two short ones overlapping it in sequence, then one on its own.
        let slots = TimelineLayout.pack([(0, 120), (0, 30), (60, 90), (200, 230)])
        #expect(slots[0] == .init(column: 0, columns: 2, span: 1))
        #expect(slots[1] == .init(column: 1, columns: 2, span: 1))
        #expect(slots[2] == .init(column: 1, columns: 2, span: 1))
        #expect(slots[3] == .init(column: 0, columns: 1, span: 1))
    }

    @Test func widensIntoFreeColumns() {
        // Three-way overlap first; the later event only collides with column 0, so it spans two.
        let slots = TimelineLayout.pack([(0, 100), (0, 30), (0, 30), (40, 60)])
        #expect(slots[3] == .init(column: 1, columns: 3, span: 2))
    }
}

@MainActor
struct PeopleParsingTests {
    @Test func parsesSuggestionsInEveryShape() throws {
        let people = OutlookPeopleService.parseSuggestions(try CalendarParsingTests.json("""
        {"Groups":[{"Suggestions":[
          {"DisplayName":"\\uE000Mor\\uE001gan Diaz","EmailAddresses":["morgan@example.com"],"Id":"1234@tenant","JobTitle":"Engineer",
           "Phones":[{"Number":"+1 555 0100"},"+1 555 0100","+1 555 0101"]},
          {"EmailAddresses":[{"Address":"sam@example.com"}],"ExternalDirectoryObjectId":"abcd","Department":7},
          {"UserPrincipalName":"upn@example.com"},
          {"Phones":[]}
        ]}]}
        """))
        #expect(people.count == 3)
        #expect(people[0].name == "Morgan Diaz")
        #expect(people[0].directoryID == "1234")
        #expect(people[0].phones == ["+1 555 0100", "+1 555 0101"])
        #expect(people[1].name == "sam@example.com" && people[1].directoryID == "abcd" && people[1].department == nil)
        #expect(people[2].email == "upn@example.com")
        #expect(OutlookPeopleService.parseSuggestions(try CalendarParsingTests.json(#"{"Groups":"nope"}"#)).isEmpty)
    }

    @Test func ranksRecentPeopleAndSkipsYouAndBigMeetings() throws {
        let crowd = (0..<30).map { #"{"EmailAddress":{"Name":"P\#($0)","Address":"p\#($0)@example.com"}}"# }.joined(separator: ",")
        let people = OutlookPeopleService.parseRecent(try CalendarParsingTests.json("""
        {"value":[
          {"Attendees":[{"EmailAddress":{"Name":"Me","Address":"ME@example.com"}},{"EmailAddress":{"Name":"Sam","Address":"sam@example.com"}}],
           "Organizer":{"EmailAddress":{"Name":"Avery","Address":"avery@example.com"}}},
          {"Attendees":[{"EmailAddress":{"Name":"Avery","Address":"Avery@example.com"}}],"Organizer":{"EmailAddress":{"Name":"Bot","Address":"not-an-address"}}},
          {"Attendees":[\(crowd)]}
        ]}
        """), myEmail: "me@example.com")
        #expect(people.map(\.name) == ["Avery", "Sam"])
    }

    @Test func mapsGraphUsers() throws {
        let person = OutlookPeopleService.user(try CalendarParsingTests.json("""
        {"id":"1","displayName":"Dana","mail":null,"userPrincipalName":"dana@example.com","businessPhones":["1","2"],"mobilePhone":"2",
         "city":"Redmond","state":"WA","country":null}
        """))
        #expect(person.email == "dana@example.com")
        #expect(person.phones == ["1", "2"])
        #expect(person.place == "Redmond, WA")
        #expect(Person(name: "Jordan (Contractor) Smith [EXT]").initials == "JS")
    }
}

@MainActor
struct ClientTests {
    final class FakeTokens: TokenProviding {
        var account = "first"
        var invalidated = 0
        let host = "https://outlook.example"
        func token(for resource: TokenResource) async throws -> String { "Bearer \(account)" }
        func invalidate(_ resource: TokenResource) {
            invalidated += 1
            account = "fresh"
        }
    }

    static func response(_ url: URL, _ status: Int, _ body: String) -> (Data, URLResponse) {
        (Data(body.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    @Test func retriesOnceWithAFreshTokenAfter401() async throws {
        let tokens = FakeTokens()
        var seen: [String] = []
        let client = M365Client(tokens: tokens) { request in
            let auth = request.value(forHTTPHeaderField: "Authorization") ?? ""
            seen.append(auth)
            return Self.response(request.url!, auth == "Bearer fresh" ? 200 : 401, #"{"ok":true}"#)
        }
        let json = try await client.json(.outlook, url: "https://outlook.example/api/v2.0/me")
        #expect(json["ok"].bool == true)
        #expect(seen == ["Bearer first", "Bearer fresh"])
        #expect(tokens.invalidated == 1)
    }

    @Test func reloadsCategoriesAfterTheAccountChanges() async throws {
        let tokens = FakeTokens()
        let client = M365Client(tokens: tokens) { request in
            let color = request.value(forHTTPHeaderField: "Authorization") == "Bearer first" ? "Preset0" : "Preset1"
            let isCategories = request.url!.path.hasSuffix("/MasterCategories")
            return Self.response(request.url!, 200, isCategories ? #"{"value":[{"DisplayName":"Work","Color":"\#(color)"}]}"# : #"{"value":[]}"#)
        }
        let service = OutlookCalendarService(client: client)
        let first = try await service.load(from: Date(), to: Date().adding(days: 1))
        tokens.account = "second"
        let second = try await service.load(from: Date(), to: Date().adding(days: 1))
        #expect(first.categories["work"] == "Preset0")
        #expect(second.categories["work"] == "Preset1")
    }

    @Test func sendsResponsesToTheRightAction() async throws {
        var captured: URLRequest?
        let client = M365Client(tokens: FakeTokens()) { request in
            captured = request
            return Self.response(request.url!, 202, "")
        }
        let event = CalendarEvent(id: "AB/C+D=", subject: "x", start: Date(), end: Date())
        try await OutlookCalendarService(client: client).respond(toEventID: event.id, with: .tentative, comment: "Running late", notifyOrganizer: false)
        let request = try #require(captured)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://outlook.example/api/v2.0/me/events/AB%2FC%2BD%3D/tentativelyaccept")
        let body = try JSON(data: try #require(request.httpBody))
        #expect(body["SendResponse"].bool == false)
        #expect(body["Comment"].string == "Running late")
    }

    @Test func surfacesServerErrors() async {
        let client = M365Client(tokens: FakeTokens()) { request in
            Self.response(request.url!, 403, #"{"error":{"message":"Access is denied."}}"#)
        }
        await #expect(throws: HTTPError.self) {
            _ = try await client.json(.graph, url: "https://graph.microsoft.com/v1.0/me")
        }
    }
}

@MainActor
struct MailTests {
    static func defaults() -> UserDefaults {
        let name = "OpenCompanionTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func parsesAddresses() {
        #expect(Recipient.parse(" sam@example.com ")?.email == "sam@example.com")
        let named = Recipient.parse("\"Sam Rivera\" <sam@example.com>")
        #expect(named?.name == "Sam Rivera" && named?.email == "sam@example.com")
        #expect(Recipient.parse("not an address") == nil)
        #expect(Recipient.parse("a@b") == nil)
        #expect(Recipient(name: "sam@example.com", email: "sam@example.com").label == "sam@example.com")
    }

    @Test func buildsTheSendRequest() async throws {
        var captured: URLRequest?
        let client = M365Client(tokens: ClientTests.FakeTokens()) { request in
            captured = request
            return ClientTests.response(request.url!, 202, "")
        }
        var message = OutgoingMessage()
        message.recipients = RecipientSet(to: [Recipient(name: "Sam", email: "sam@example.com")], cc: [Recipient(email: "cc@example.com")],
                                          bcc: [Recipient(email: "bcc@example.com")])
        message.subject = "Hello"
        message.html = "<div>Hi</div>"
        message.importance = .high
        message.requestReadReceipt = true
        message.saveToSentItems = false
        message.attachments = [MailAttachment(name: "a.txt", contentType: "text/plain", data: Data("abc".utf8))]
        try await OutlookMailService(client: client).send(message)

        let request = try #require(captured)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://outlook.example/api/v2.0/me/sendmail")
        let body = try JSON(data: try #require(request.httpBody))
        #expect(body["SaveToSentItems"].bool == false)
        let sent = body["Message"]
        #expect(sent["Subject"].string == "Hello")
        #expect(sent["Body"]["ContentType"].string == "HTML")
        #expect(sent["Importance"].string == "High")
        #expect(sent["IsReadReceiptRequested"].bool == true)
        #expect(sent["IsDeliveryReceiptRequested"].bool == false)
        #expect(sent["ToRecipients"].array.first?["EmailAddress"]["Address"].string == "sam@example.com")
        #expect(sent["ToRecipients"].array.first?["EmailAddress"]["Name"].string == "Sam")
        #expect(sent["CcRecipients"].array.count == 1 && sent["BccRecipients"].array.count == 1)
        #expect(sent["Attachments"].array.first?["ContentBytes"].string == "YWJj")
    }

    @Test func remembersRecipientsAndListsAcrossLaunches() async throws {
        let defaults = Self.defaults()
        let store = MailStore(source: DemoMailSource(), people: nil, defaults: defaults)
        var message = OutgoingMessage()
        message.recipients = RecipientSet(to: [Recipient(name: "Sam Rivera", email: "sam@example.com")], cc: [Recipient(email: "avery@example.com")])
        try await store.send(message)
        store.remember(RecipientSet(to: [Recipient(name: "Morgan Diaz", email: "morgan@example.com")]), at: Date().addingTimeInterval(60))
        store.saveList(named: "Design team", recipients: message.recipients)
        store.saveList(named: "design TEAM", recipients: RecipientSet(to: [Recipient(email: "only@example.com")]))

        let reopened = MailStore(source: DemoMailSource(), people: nil, defaults: defaults)
        #expect(reopened.recents.map(\.recipient.email) == ["morgan@example.com", "sam@example.com", "avery@example.com"])
        #expect(reopened.lastRecipients?.to.first?.email == "morgan@example.com")
        #expect(reopened.lists.count == 1 && reopened.lists.first?.recipients.to.first?.email == "only@example.com")
        #expect(reopened.remembered(matching: "riv", excluding: []).map(\.email) == ["sam@example.com"])
        #expect(reopened.remembered(matching: "", excluding: ["sam@example.com"]).map(\.email) == ["morgan@example.com", "avery@example.com"])

        defaults.set(false, forKey: MailStore.rememberKey)
        message.recipients = RecipientSet(to: [Recipient(email: "new@example.com")])
        try await reopened.send(message)
        #expect(!reopened.recents.contains { $0.recipient.email == "new@example.com" })
        reopened.forget()
        #expect(reopened.recents.isEmpty && reopened.lists.count == 1)
    }

    @Test func mergesRecipientSetsWithoutDuplicates() {
        var set = RecipientSet(to: [Recipient(email: "a@example.com")])
        set.merge(RecipientSet(to: [Recipient(email: "A@example.com"), Recipient(email: "b@example.com")], cc: [Recipient(email: "b@example.com"), Recipient(email: "c@example.com")]))
        #expect(set.to.map(\.email) == ["a@example.com", "b@example.com"])
        #expect(set.cc.map(\.email) == ["c@example.com"])
    }

    @Test func exportsRichTextAsHTML() throws {
        let base = RichTextController.baseAttributes
        let text = NSMutableAttributedString(string: "Hi <team> & all\n", attributes: base)
        var bold = base
        bold[.font] = NSFont.boldSystemFont(ofSize: 14)
        text.append(NSAttributedString(string: "Important", attributes: bold))
        var link = base
        link[.link] = try #require(URL(string: "https://example.com/a?b=1&c=2"))
        text.append(NSAttributedString(string: " link", attributes: link))
        var red = base
        red[.foregroundColor] = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        red[.font] = NSFont.systemFont(ofSize: 28)
        red[.underlineStyle] = NSUnderlineStyle.single.rawValue
        text.append(NSAttributedString(string: "\n\nbig\n", attributes: red))
        let list = NSMutableParagraphStyle()
        list.textLists = [NSTextList(markerFormat: .decimal, options: 0)]
        var item = base
        item[.paragraphStyle] = list
        text.append(NSAttributedString(string: "\t1.\tFirst\n\t2.\tSecond\n", attributes: item))
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        var middle = base
        middle[.paragraphStyle] = centered
        text.append(NSAttributedString(string: "End", attributes: middle))

        let html = HTMLExport.html(from: text)
        #expect(html.hasPrefix("<div style=\"font-family:Aptos"))
        #expect(html.contains("<div>Hi &lt;team&gt; &amp; all</div>"))
        // The default text colour is never sent, so mail doesn't arrive white-on-white from dark mode.
        #expect(html.contains("<div><b>Important</b><a href=\"https://example.com/a?b=1&amp;c=2\"> link</a></div>"))
        #expect(html.contains("<div><br></div>"))
        #expect(html.contains("<div><span style=\"font-size:22pt;color:#ff0000\"><u>big</u></span></div>"))
        #expect(html.contains("<ol><li>First</li><li>Second</li></ol>"))
        #expect(html.contains("<div style=\"text-align:center\">End</div>"))
    }
}

@MainActor
struct AppointmentListTests {
    static func event(_ id: String, _ subject: String, hour: Int, response: String = "Accepted", change: (inout CalendarEvent) -> Void = { _ in }) -> CalendarEvent {
        let start = Date().startOfDay.addingTimeInterval(Double(hour) * 3600 + 86_400)
        var event = CalendarEvent(id: id, subject: subject, start: start, end: start.addingTimeInterval(1800))
        event.response = response
        event.organizer = "Org \(id)"
        change(&event)
        return event
    }

    final class Source: CalendarSource {
        var events: [CalendarEvent]
        var responded: [(id: String, response: MeetingResponse, comment: String, notify: Bool)] = []
        var failing: Set<String> = []
        init(_ events: [CalendarEvent]) { self.events = events }

        func load(from start: Date, to end: Date) async throws -> CalendarData { CalendarData(events: events, categories: [:]) }
        func detail(for event: CalendarEvent) async throws -> EventDetail {
            EventDetail(body: "", attendees: [], joinURL: nil, responseRequested: true, response: event.response)
        }
        func respond(toEventID eventID: String, with response: MeetingResponse, comment: String, notifyOrganizer: Bool) async throws {
            if failing.contains(eventID) { throw HTTPError(status: 403, message: nil) }
            responded.append((eventID, response, comment, notifyOrganizer))
            for index in events.indices where events[index].id == eventID || events[index].seriesMasterID == eventID {
                events[index].response = response.status
            }
        }
        func freeBusy(for emails: [String], from start: Date, to end: Date, slotMinutes: Int, ignoring: DateInterval?) async throws -> FreeBusy {
            FreeBusy(start: start, slotMinutes: slotMinutes, people: [:])
        }
        func reschedule(eventID: String, start: Date, end: Date) async throws {
            for index in events.indices where events[index].id == eventID {
                events[index].start = start
                events[index].end = end
            }
        }
        func create(_ meeting: NewMeeting) async throws {
            events.append(CalendarEvent(id: UUID().uuidString, subject: meeting.subject, start: meeting.start, end: meeting.end))
        }
        var cancelled: [(id: String, comment: String)] = []
        func forward(eventID: String, to recipients: [Recipient], comment: String) async throws {}
        func rooms() async throws -> [Recipient] { [] }
        func workingHours() async throws -> WorkingHours { WorkingHours() }
        func events(of email: String, from start: Date, to end: Date) async throws -> [CalendarEvent] { events }
        var deleted: [String] = []
        func update(eventID: String, changes: MeetingChanges) async throws {
            for index in events.indices where events[index].id == eventID { events[index].subject = changes.subject ?? events[index].subject }
        }
        func cancel(eventID: String, comment: String) async throws {
            cancelled.append((eventID, comment))
            events.removeAll { $0.id == eventID || $0.seriesMasterID == eventID }
        }
        func delete(eventID: String) async throws {
            deleted.append(eventID)
            events.removeAll { $0.id == eventID }
        }
        func proposeNewTime(eventID: String, start: Date, end: Date, response: MeetingResponse, comment: String) async throws {
            for index in events.indices where events[index].id == eventID { events[index].response = response.status }
        }
    }

    static func sample() -> [CalendarEvent] {
        [
            event("1", "Bravo", hour: 10, response: "NotResponded") { $0.seriesMasterID = "S"; $0.isRecurring = true },
            event("2", "alpha", hour: 9, response: "NotResponded") { $0.seriesMasterID = "S"; $0.isRecurring = true },
            event("3", "Charlie", hour: 11),
            event("4", "Mine", hour: 12, response: "Organizer") { $0.isOrganizer = true },
            event("5", "Gone", hour: 13, response: "NotResponded") { $0.isCancelled = true },
            event("6", "Delta", hour: 8, response: "None"),
        ]
    }

    @Test func filtersAndCounts() async {
        let list = AppointmentList(store: CalendarStore(source: Source(Self.sample())), defaults: MailTests.defaults())
        await list.load()
        #expect(list.count(for: .all) == 6)
        #expect(list.count(for: .needsResponse) == 3)
        #expect(list.count(for: .organizer) == 1 && list.count(for: .cancelled) == 1 && list.count(for: .accepted) == 1)
        list.filter = .needsResponse
        #expect(list.rows(matching: "").map(\.subject) == ["Delta", "alpha", "Bravo"])
        #expect(list.rows(matching: "brav").map(\.id) == ["1"])
    }

    @Test func remembersSortFilterAndPeriod() async {
        let defaults = MailTests.defaults()
        let list = AppointmentList(store: CalendarStore(source: Source(Self.sample())), defaults: defaults)
        await list.load()
        list.sortOrder = [KeyPathComparator(\CalendarEvent.subject, order: .reverse)]
        list.filter = .needsResponse
        list.period = .next90
        list.options.wholeSeries = true
        #expect(list.rows(matching: "").map(\.subject) == ["Delta", "Bravo", "alpha"])

        let reopened = AppointmentList(store: CalendarStore(source: Source(Self.sample())), defaults: defaults)
        #expect(reopened.filter == .needsResponse && reopened.period == .next90 && reopened.options.wholeSeries)
        #expect(reopened.sortOrder.first?.keyPath == \CalendarEvent.subject && reopened.sortOrder.first?.order == .reverse)
    }

    @Test func respondsInBulkSkippingWhatCannotBeAnswered() async {
        let source = Source(Self.sample())
        source.failing = ["6"]
        let list = AppointmentList(store: CalendarStore(source: source), defaults: MailTests.defaults())
        await list.load()
        list.options.comment = "On leave"
        list.options.notifyOrganizer = false
        await list.respond(.decline, to: list.events)
        #expect(source.responded.map(\.id) == ["1", "2", "3"])
        #expect(source.responded.allSatisfy { $0.response == .decline && $0.comment == "On leave" && !$0.notify })
        #expect(list.resultMessage?.contains("Declined 3 invitations. 1 failed") == true)
        #expect(list.options.comment.isEmpty)
        #expect(list.count(for: .declined) == 3)
    }

    @Test func answersASeriesOnce() async {
        let source = Source(Self.sample())
        let list = AppointmentList(store: CalendarStore(source: source), defaults: MailTests.defaults())
        await list.load()
        list.options.wholeSeries = true
        await list.respond(.accept, to: list.events(withIDs: ["1", "2"]))
        #expect(source.responded.map(\.id) == ["S"])
        #expect(list.count(for: .needsResponse) == 1)
    }
}

@MainActor
struct SchedulingTests {
    static let start = Date(timeIntervalSince1970: 1_777_881_600) // 2026-05-04T08:00:00Z

    @Test func readsFreeBusyFromItemsViewsAndErrors() throws {
        let json = try CalendarParsingTests.json("""
        {"value":[
          {"scheduleId":"Sam@Example.com","availabilityView":"0022",
           "scheduleItems":[
             {"status":"busy","start":{"dateTime":"2026-05-04T09:00:00.0000000","timeZone":"UTC"},"end":{"dateTime":"2026-05-04T10:00:00.0000000","timeZone":"UTC"}},
             {"status":"tentative","start":{"dateTime":"2026-05-04T08:15:00.0000000"},"end":{"dateTime":"2026-05-04T08:30:00.0000000"}},
             {"status":"oof","start":{"dateTime":"2026-05-04T09:30:00.0000000"},"end":{"dateTime":"2026-05-04T11:00:00.0000000"}}]},
          {"scheduleId":"view@example.com","availabilityView":"0124"},
          {"ScheduleId":"old@example.com","AvailabilityView":"2","ScheduleItems":[
             {"Status":"Busy","Start":{"DateTime":"2026-05-04T08:00:00"},"End":{"DateTime":"2026-05-04T08:30:00"}}]},
          {"scheduleId":"outside@partner.example","error":{"message":"not found"}}
        ]}
        """)
        // The 9:00-10:00 meeting is the one being moved, so it must not block its own slot.
        let moving = DateInterval(start: Self.start.addingTimeInterval(3600), end: Self.start.addingTimeInterval(7200))
        let people = OutlookCalendarService.freeBusy(json, start: Self.start, slots: 4, slotMinutes: 30, ignoring: moving)
        #expect(people["sam@example.com"] == [.tentative, .free, .free, .outOfOffice])
        #expect(people["view@example.com"] == [.free, .tentative, .busy, .elsewhere])
        #expect(people["old@example.com"] == [.busy, .free, .free, .free])
        #expect(people["outside@partner.example"] == [.unknown, .unknown, .unknown, .unknown])
        let kept = OutlookCalendarService.freeBusy(json, start: Self.start, slots: 4, slotMinutes: 30, ignoring: nil)
        #expect(kept["sam@example.com"] == [.tentative, .free, .busy, .outOfOffice])
    }

    @Test func findsTimesWhenEveryoneIsFree() {
        let busy = FreeBusy(start: Self.start, slotMinutes: 30, people: [
            "a@example.com": [.busy, .free, .free, .free, .tentative, .free],
            "b@example.com": [.free, .free, .elsewhere, .busy, .free, .free],
            "c@example.com": Array(repeating: .unknown, count: 6),
        ])
        let window = DateInterval(start: Self.start, duration: 3 * 3600)
        let everyone = ["A@example.com", "b@example.com", "c@example.com", "nobody@example.com"]
        let hour = busy.openings(lasting: 3600, for: everyone, within: window)
        #expect(hour == [Self.start.addingTimeInterval(1800)])
        let half = busy.openings(lasting: 1800, for: everyone, within: window)
        #expect(half.map { Int($0.timeIntervalSince(Self.start)) / 1800 } == [1, 2, 5])
        #expect(busy.status(of: "a@example.com", from: Self.start, to: Self.start.addingTimeInterval(3600)) == .busy)
        #expect(busy.status(of: "c@example.com", from: Self.start, to: Self.start.addingTimeInterval(3600)) == .unknown)
        #expect(busy.status(of: "nobody@example.com", from: Self.start, to: Self.start.addingTimeInterval(3600)) == nil)
    }

    @Test func sendsTheNewTimeWhenRescheduling() async throws {
        var captured: URLRequest?
        let client = M365Client(tokens: ClientTests.FakeTokens()) { request in
            captured = request
            return ClientTests.response(request.url!, 200, "{}")
        }
        try await OutlookCalendarService(client: client).reschedule(eventID: "AB=", start: Self.start, end: Self.start.addingTimeInterval(2700))
        let request = try #require(captured)
        #expect(request.httpMethod == "PATCH")
        #expect(request.url?.absoluteString == "https://outlook.example/api/v2.0/me/events/AB%3D")
        let body = try JSON(data: try #require(request.httpBody))
        #expect(body["Start"]["DateTime"].string == "2026-05-04T08:00:00" && body["Start"]["TimeZone"].string == "UTC")
        #expect(body["End"]["DateTime"].string == "2026-05-04T08:45:00")
    }

    @Test func fallsBackToGraphWhenOutlookRefuses() async throws {
        var urls: [String] = []
        let client = M365Client(tokens: ClientTests.FakeTokens()) { request in
            urls.append(request.url!.absoluteString)
            if request.url!.host != "graph.microsoft.com" { return ClientTests.response(request.url!, 404, "{}") }
            return ClientTests.response(request.url!, 200, #"{"value":[{"scheduleId":"a@example.com","availabilityView":"20"}]}"#)
        }
        let result = try await OutlookCalendarService(client: client)
            .freeBusy(for: ["A@example.com"], from: Self.start, to: Self.start.addingTimeInterval(3600), slotMinutes: 30, ignoring: nil)
        #expect(urls == ["https://outlook.example/api/beta/me/calendar/getschedule", "https://graph.microsoft.com/v1.0/me/calendar/getSchedule"])
        #expect(result.people["a@example.com"] == [.busy, .free])
    }
}

@MainActor
struct SampleDataTests {
    @Test func realStoreDropsDemoPeople() {
        let defaults = MailTests.defaults()
        let demo = MailStore(source: DemoMailSource(), people: nil, defaults: defaults)
        demo.remember(RecipientSet(to: [Recipient(name: "Morgan Diaz", email: "morgan@example.com"), Recipient(name: "Real Person", email: "real@contoso.com")]))
        demo.saveList(named: "Samples", recipients: RecipientSet(to: [Recipient(email: "sam@example.com")]))
        demo.saveList(named: "Mixed", recipients: RecipientSet(to: [Recipient(email: "real@contoso.com")], cc: [Recipient(email: "avery@EXAMPLE.com")]))

        let real = MailStore(source: DemoMailSource(), people: nil, defaults: defaults, discardingSampleData: true)
        #expect(real.recents.map(\.recipient.email) == ["real@contoso.com"])
        #expect(real.lastRecipients?.all.map(\.email) == ["real@contoso.com"])
        #expect(real.lists.map(\.name) == ["Mixed"] && real.lists.first?.recipients.cc.isEmpty == true)
        // The clean-up is saved, not just applied in memory.
        let reopened = MailStore(source: DemoMailSource(), people: nil, defaults: defaults)
        #expect(reopened.recents.count == 1 && reopened.lists.count == 1)
    }

    @Test func demoRunsUseTheirOwnStore() {
        // Tests run the app in demo mode; nothing it saves may land in the real settings.
        let model = AppModel()
        #expect(model.isDemo)
        let marker = Recipient(name: "Marker", email: "marker-\(UUID().uuidString)@example.com")
        model.mail.remember(RecipientSet(to: [marker]))
        let real = MailStore(source: DemoMailSource(), people: nil, defaults: .standard)
        #expect(!real.recents.contains { $0.recipient.id == marker.id })
        model.mail.forget(includingLists: false)
    }
}

@MainActor
struct BusyDayTests {
    @Test func marksEveryDayAnEventTouches() async {
        let start = Date(timeIntervalSince1970: 1_780_000_000).startOfDay
        var twoDay = CalendarEvent(id: "a", subject: "Offsite", start: start.adding(days: 2).addingTimeInterval(9 * 3600), end: start.adding(days: 3).addingTimeInterval(17 * 3600))
        twoDay.response = "Accepted"
        var cancelled = CalendarEvent(id: "b", subject: "Gone", start: start.adding(days: 5), end: start.adding(days: 5).addingTimeInterval(3600))
        cancelled.isCancelled = true
        var allDay = CalendarEvent(id: "c", subject: "Holiday", start: start.adding(days: 7), end: start.adding(days: 8))
        allDay.isAllDay = true
        let days = CalendarStore.days(coveredBy: [twoDay, cancelled, allDay], from: start, count: 14)
        #expect(days == [start.adding(days: 2), start.adding(days: 3), start.adding(days: 7)])

        let source = AppointmentListTests.Source([twoDay, cancelled, allDay])
        let store = CalendarStore(source: source)
        await store.loadBusyDays(forMonthContaining: start.adding(days: 2))
        #expect(store.busyDays.contains(start.adding(days: 2)) && !store.busyDays.contains(start.adding(days: 5)))
    }
}

@MainActor
struct MeetingActionTests {
    @Test func picksParticipantsWithoutYouRoomsOrDuplicates() {
        var event = CalendarEvent(id: "1", subject: "Sync", start: Date(), end: Date().addingTimeInterval(1800))
        event.organizer = "Avery"
        event.organizerEmail = "avery@example.com"
        let attendees = [
            Attendee(name: "Me", email: "ME@example.com", type: "Required", response: "Accepted"),
            Attendee(name: "Avery", email: "Avery@example.com", type: "Required", response: "Organizer"),
            Attendee(name: "Sam", email: "sam@example.com", type: "Required", response: "None"),
            Attendee(name: "Room 4", email: "room4@example.com", type: "Resource", response: "Accepted"),
            Attendee(name: "Riley", email: "riley@example.com", type: "Optional", response: "None"),
            Attendee(name: "No address", email: nil, type: "Required", response: "None"),
        ]
        let people = AppModel.participants(of: event, attendees: attendees, excluding: "me@example.com")
        #expect(people.required.map(\.email) == ["avery@example.com", "sam@example.com"])
        #expect(people.optional.map(\.email) == ["riley@example.com"])

        event.isOrganizer = true
        let mine = AppModel.participants(of: event, attendees: attendees, excluding: "me@example.com")
        #expect(mine.required.map(\.email) == ["Avery@example.com", "sam@example.com"])
    }

    @Test func summarizesAMeetingForPasting() {
        var event = CalendarEvent(id: "1", subject: "Design review", start: Date(), end: Date().addingTimeInterval(3600))
        event.location = "Room 4"
        event.organizer = "Avery Lee"
        event.joinURL = URL(string: "https://teams.microsoft.com/l/meetup-join/x")
        let lines = AppModel.summary(of: event).split(separator: "\n").map(String.init)
        #expect(lines.count == 5)
        #expect(lines.first == "Design review" && lines[2] == "Room 4" && lines[3] == "Organizer: Avery Lee")
        #expect(lines.last == "https://teams.microsoft.com/l/meetup-join/x")
    }
}

@MainActor
struct NewMeetingTests {
    @Test func buildsTheInvitation() async throws {
        var captured: URLRequest?
        let client = M365Client(tokens: ClientTests.FakeTokens()) { request in
            captured = request
            return ClientTests.response(request.url!, 201, "{}")
        }
        let service = OutlookCalendarService(client: client)
        var meeting = NewMeeting(subject: "Roadmap", start: SchedulingTests.start, end: SchedulingTests.start.addingTimeInterval(1800))
        meeting.required = [Recipient(name: "Sam", email: "sam@example.com")]
        meeting.optional = [Recipient(email: "riley@example.com")]
        meeting.location = "Room 4"
        meeting.notes = "Agenda"
        try await service.create(meeting)

        var request = try #require(captured)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://outlook.example/api/beta/me/events")
        var body = try JSON(data: try #require(request.httpBody))
        #expect(body["Subject"].string == "Roadmap" && body["Location"]["DisplayName"].string == "Room 4")
        #expect(body["Start"]["DateTime"].string == "2026-05-04T08:00:00" && body["End"]["DateTime"].string == "2026-05-04T08:30:00")
        #expect(body["IsOnlineMeeting"].bool == true && body["OnlineMeetingProvider"].string == "TeamsForBusiness")
        let attendees = body["Attendees"].array
        #expect(attendees.map { $0["Type"].string } == ["Required", "Optional"])
        #expect(attendees.first?["EmailAddress"]["Address"].string == "sam@example.com")
        #expect(body["Body"]["Content"].string == "Agenda")
        #expect(body["Body"]["ContentType"].string == "Text")

        meeting.isTeamsMeeting = false
        meeting.location = ""
        meeting.notes = "<div>Agenda</div>"
        meeting.notesAreHTML = true
        try await service.create(meeting)
        request = try #require(captured)
        #expect(request.url?.absoluteString == "https://outlook.example/api/v2.0/me/events")
        body = try JSON(data: try #require(request.httpBody))
        #expect(!body["IsOnlineMeeting"].exists && !body["Location"].exists)
        #expect(body["Body"]["ContentType"].string == "HTML")
    }
}

@MainActor
struct PeoplePickerTests {
    @Test func ranksNameStartsAheadOfLooserMatches() {
        #expect(MailStore.matchRank(name: "Peters, Joshua", email: "jospeters@contoso.com", query: "jos") == 0)
        #expect(MailStore.matchRank(name: "Nolte, Joseph", email: "jnolte@contoso.com", query: "Jos") == 0)
        #expect(MailStore.matchRank(name: "Quennie Jose", email: "q.jose@contoso.com", query: "jos") == 0)
        #expect(MailStore.matchRank(name: "Banjos, Ann", email: "abanjos@contoso.com", query: "jos") == 1)
        #expect(MailStore.matchRank(name: "Szabo, Brandon", email: "bszabo@contoso.com", query: "jos") == 2)
        #expect(MailStore.matchRank(name: "Anyone", email: "a@contoso.com", query: " ") == 0)
    }

    @Test func offersRememberedPeopleThenTheDirectoryBestFirst() async {
        final class Directory: PeopleSource {
            func search(_ query: String, size: Int) async throws -> [Person] {
                [Person(name: "Szabo, Brandon", email: "bszabo@contoso.com", title: "Engineer"),
                 Person(name: "No Address"),
                 Person(name: "Peters, Joshua", email: "jospeters@contoso.com", title: "Director", department: "Sales"),
                 Person(name: "Nolte, Joseph", email: "jnolte@contoso.com")]
            }
            func recent(excluding myEmail: String) async throws -> [Person] { [] }
            func org(for key: String) async throws -> OrgView { throw PersonNotFound() }
            func photo(for email: String) async -> Data? { nil }
            func presence(for directoryIDs: [String]) async throws -> [String: Presence] { [:] }
            func reset() {}
        }
        let defaults = MailTests.defaults()
        let store = MailStore(source: DemoMailSource(), people: PeopleStore(source: Directory(), defaults: defaults), defaults: defaults)
        store.remember(RecipientSet(to: [Recipient(name: "Nolte, Joseph", email: "jnolte@contoso.com")]))

        let offered = await store.suggestions(for: "jos", excluding: [])
        #expect(offered.map(\.recipient.email) == ["jnolte@contoso.com", "jospeters@contoso.com", "bszabo@contoso.com"])
        #expect(offered[0].isRemembered && !offered[1].isRemembered)
        #expect(offered[1].detail == "Director · Sales")
        let withoutJoshua = await store.suggestions(for: "jos", excluding: ["jospeters@contoso.com"])
        #expect(!withoutJoshua.contains { $0.id == "jospeters@contoso.com" })
    }
}

@MainActor
struct MeetingChangeTests {
    static func capturing() -> (OutlookCalendarService, () -> URLRequest?) {
        var captured: URLRequest?
        let client = M365Client(tokens: ClientTests.FakeTokens()) { request in
            captured = request
            return ClientTests.response(request.url!, 200, "{}")
        }
        return (OutlookCalendarService(client: client), { captured })
    }

    @Test func sendsOnlyWhatChanged() async throws {
        let (service, last) = Self.capturing()
        var changes = MeetingChanges()
        #expect(changes.isEmpty)
        try await service.update(eventID: "E1", changes: changes)
        #expect(last() == nil)

        changes.subject = "New title"
        changes.attendees = [Attendee(name: "Sam", email: "sam@example.com", type: "Required", response: "None"),
                             Attendee(name: "Room 4", email: "room4@example.com", type: "Resource", response: "None"),
                             Attendee(name: "No address", email: nil, type: "Optional", response: "None")]
        try await service.update(eventID: "E1", changes: changes)
        let request = try #require(last())
        #expect(request.httpMethod == "PATCH" && request.url?.absoluteString == "https://outlook.example/api/v2.0/me/events/E1")
        let body = try JSON(data: try #require(request.httpBody))
        #expect(body["Subject"].string == "New title")
        #expect(!body["Start"].exists && !body["Location"].exists && !body["Body"].exists)
        #expect(body["Attendees"].array.map { $0["Type"].string } == ["Required", "Resource"])
    }

    @Test func cancelsWithAMessageAndDeletesQuietly() async throws {
        let (service, last) = Self.capturing()
        try await service.cancel(eventID: "E1", comment: "Moved to next week")
        var request = try #require(last())
        #expect(request.httpMethod == "POST" && request.url?.absoluteString == "https://outlook.example/api/beta/me/events/E1/cancel")
        #expect(try JSON(data: try #require(request.httpBody))["Comment"].string == "Moved to next week")
        try await service.delete(eventID: "E1")
        request = try #require(last())
        #expect(request.httpMethod == "DELETE" && request.url?.absoluteString == "https://outlook.example/api/v2.0/me/events/E1")
    }

    @Test func proposesATimeWithATentativeOrDeclineAnswer() async throws {
        let (service, last) = Self.capturing()
        let start = SchedulingTests.start
        // An acceptance can't carry a proposal, so it goes out as tentative.
        try await service.proposeNewTime(eventID: "E1", start: start, end: start.addingTimeInterval(1800), response: .accept, comment: "Clash")
        var request = try #require(last())
        #expect(request.url?.absoluteString == "https://outlook.example/api/beta/me/events/E1/tentativelyaccept")
        let body = try JSON(data: try #require(request.httpBody))
        #expect(body["ProposedNewTime"]["Start"]["DateTime"].string == "2026-05-04T08:00:00")
        #expect(body["ProposedNewTime"]["End"]["DateTime"].string == "2026-05-04T08:30:00")
        #expect(body["SendResponse"].bool == true && body["Comment"].string == "Clash")
        try await service.proposeNewTime(eventID: "E1", start: start, end: start.addingTimeInterval(1800), response: .decline, comment: "")
        request = try #require(last())
        #expect(request.url?.absoluteString == "https://outlook.example/api/beta/me/events/E1/decline")
    }

    @Test func cancelsMeetingsButDeletesSoloEventsAndHandlesSeries() async throws {
        let events = AppointmentListTests.sample()
        let source = AppointmentListTests.Source(events)
        let store = CalendarStore(source: source)
        try await store.cancel(events[2], comment: "Off", hasAttendees: true, wholeSeries: false)
        try await store.cancel(events[3], comment: "ignored", hasAttendees: false, wholeSeries: false)
        try await store.cancel(events[0], comment: "", hasAttendees: true, wholeSeries: true)
        #expect(source.cancelled.map(\.id) == ["3", "S"])
        #expect(source.cancelled.first?.comment == "Off")
        #expect(source.deleted == ["4"])
        #expect(!source.events.contains { $0.seriesMasterID == "S" })
    }
}

@MainActor
struct RecurrenceAndConflictTests {
    static var newYork: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }

    @Test func repeatingMeetingsUseLocalTimeAndAPattern() throws {
        let calendar = Self.newYork
        // Thursday 3 December 2026, 3:00 PM in New York.
        let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 15)))
        var meeting = NewMeeting(subject: "Sync", start: start, end: start.addingTimeInterval(1800))
        meeting.isTeamsMeeting = false
        meeting.recurrence = Recurrence(frequency: .everyTwoWeeks, end: .after(6))
        var body = JSON(OutlookCalendarService.payload(meeting, calendar: calendar))
        #expect(body["Start"]["DateTime"].string == "2026-12-03T15:00:00" && body["Start"]["TimeZone"].string == "America/New_York")
        #expect(body["Recurrence"]["Pattern"]["Type"].string == "Weekly")
        #expect(body["Recurrence"]["Pattern"]["Interval"].double == 2)
        #expect(body["Recurrence"]["Pattern"]["DaysOfWeek"].array.compactMap(\.string) == ["Thursday"])
        #expect(body["Recurrence"]["Range"]["Type"].string == "Numbered" && body["Recurrence"]["Range"]["NumberOfOccurrences"].double == 6)
        #expect(body["Recurrence"]["Range"]["StartDate"].string == "2026-12-03")

        meeting.recurrence = Recurrence(frequency: .weekdays, end: .on(start.addingTimeInterval(30 * 86_400)))
        body = JSON(OutlookCalendarService.payload(meeting, calendar: calendar))
        #expect(body["Recurrence"]["Pattern"]["DaysOfWeek"].array.count == 5)
        #expect(body["Recurrence"]["Range"]["Type"].string == "EndDate" && body["Recurrence"]["Range"]["EndDate"].string == "2027-01-02")

        meeting.recurrence = Recurrence(frequency: .monthly)
        body = JSON(OutlookCalendarService.payload(meeting, calendar: calendar))
        #expect(body["Recurrence"]["Pattern"]["Type"].string == "AbsoluteMonthly" && body["Recurrence"]["Pattern"]["DayOfMonth"].double == 3)
        #expect(body["Recurrence"]["Range"]["Type"].string == "NoEnd")
    }

    @Test func allDayEventsRunMidnightToMidnightAndRoomsAreResources() throws {
        let calendar = Self.newYork
        let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 15)))
        var meeting = NewMeeting(subject: "Offsite", start: start, end: start.addingTimeInterval(1800))
        meeting.isAllDay = true
        meeting.isTeamsMeeting = false
        meeting.rooms = [Recipient(name: "Boardroom", email: "boardroom@example.com")]
        let body = JSON(OutlookCalendarService.payload(meeting, calendar: calendar))
        #expect(body["IsAllDay"].bool == true)
        #expect(body["Start"]["DateTime"].string == "2026-12-03T00:00:00" && body["End"]["DateTime"].string == "2026-12-04T00:00:00")
        #expect(body["Attendees"].array.first?["Type"].string == "Resource")
        #expect(body["Location"]["DisplayName"].string == "Boardroom")
        #expect(!body["Recurrence"].exists)
    }

    @Test func findsDoubleBookings() {
        let base = Date(timeIntervalSince1970: 1_780_000_000)
        func event(_ id: String, _ from: Double, _ to: Double, change: (inout CalendarEvent) -> Void = { _ in }) -> CalendarEvent {
            var e = CalendarEvent(id: id, subject: "Meeting \(id)", start: base.addingTimeInterval(from * 60), end: base.addingTimeInterval(to * 60))
            change(&e)
            return e
        }
        let conflicts = CalendarEvent.conflicts(in: [
            event("a", 0, 60), event("b", 30, 90), event("c", 60, 120),
            event("free", 0, 120) { $0.showAs = "Free" }, event("declined", 0, 120) { $0.response = "Declined" },
            event("later", 200, 230),
        ])
        #expect(conflicts["a"] == ["Meeting b"])
        #expect(Set(conflicts["b"] ?? []) == ["Meeting a", "Meeting c"])
        #expect(conflicts["c"] == ["Meeting b"])
        #expect(conflicts["free"] == nil && conflicts["declined"] == nil && conflicts["later"] == nil)
    }

    @Test func forwardsAnInvitation() async throws {
        let (service, last) = MeetingChangeTests.capturing()
        try await service.forward(eventID: "E1", to: [Recipient(name: "Sam", email: "sam@example.com")], comment: "FYI")
        let request = try #require(last())
        #expect(request.httpMethod == "POST" && request.url?.absoluteString == "https://outlook.example/api/beta/me/events/E1/forward")
        let body = try JSON(data: try #require(request.httpBody))
        #expect(body["Comment"].string == "FYI" && body["ToRecipients"].array.first?["EmailAddress"]["Address"].string == "sam@example.com")
    }
}

@MainActor
struct WorkingHoursTests {
    @Test func readsOutlookWorkingHours() throws {
        let hours = OutlookCalendarService.workingHours(try CalendarParsingTests.json("""
        {"WorkingHours":{"DaysOfWeek":["Monday","Tuesday","Wednesday","Thursday"],"StartTime":"07:30:00.0000000","EndTime":"16:00:00.0000000"}}
        """))
        #expect(hours.start == 450 && hours.end == 960 && hours.days == [2, 3, 4, 5])
        #expect(OutlookCalendarService.workingHours(try CalendarParsingTests.json("{}")) == WorkingHours())
    }

    @Test func findsTheNextGapInWorkingHours() throws {
        let calendar = RecurrenceAndConflictTests.newYork
        // Thursday 3 December 2026.
        func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
        }
        func busy(_ from: Date, _ to: Date) -> CalendarEvent { CalendarEvent(id: UUID().uuidString, subject: "x", start: from, end: to) }
        let hours = WorkingHours()
        let events = [busy(at(3, 13), at(3, 14)), busy(at(3, 14, 30), at(3, 16, 30))]

        // 30 minutes fits between the two meetings; an hour doesn't, and 4:30-5:00 is too short, so it rolls to Friday.
        let short = try #require(hours.nextFreeSlot(of: 1800, after: at(3, 13, 5), around: events, calendar: calendar))
        #expect(short.start == at(3, 14))
        let long = try #require(hours.nextFreeSlot(of: 3600, after: at(3, 13, 5), around: events, calendar: calendar))
        #expect(long.start == at(4, 8))
        // After hours on Friday skips the weekend.
        let monday = try #require(hours.nextFreeSlot(of: 3600, after: at(4, 18), around: [], calendar: calendar))
        #expect(monday.start == at(7, 8))
        // Starts land on a quarter hour.
        let rounded = try #require(hours.nextFreeSlot(of: 1800, after: at(3, 9, 7), around: [], calendar: calendar))
        #expect(rounded.start == at(3, 9, 15))
        #expect(hours.interval(on: at(5, 12), calendar: calendar) == nil)
    }
}

@MainActor
struct AutomationTests {
    @Test func autoJoinsOnlyMeetingsStartingNow() {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        func event(_ id: String, startingIn seconds: Double, change: (inout CalendarEvent) -> Void = { _ in }) -> CalendarEvent {
            var e = CalendarEvent(id: id, subject: id, start: now.addingTimeInterval(seconds), end: now.addingTimeInterval(seconds + 1800))
            e.joinURL = URL(string: "https://teams.microsoft.com/l/meetup-join/\(id)")
            change(&e)
            return e
        }
        let events = [
            event("now", startingIn: 0), event("justStarted", startingIn: -40), event("soon", startingIn: 8),
            event("later", startingIn: 300), event("old", startingIn: -120), event("joined", startingIn: 0),
            event("declined", startingIn: 0) { $0.response = "Declined" }, event("noLink", startingIn: 0) { $0.joinURL = nil },
        ]
        let due = AppModel.dueToAutoJoin(events, now: now, alreadyJoined: ["joined"])
        #expect(Set(due.map(\.id)) == ["now", "justStarted", "soon"])
    }

    @Test func describesWhatIsNext() {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        #expect(NextMeetingIntent.summary(of: nil, now: now) == "Nothing else is on your calendar today.")
        var event = CalendarEvent(id: "1", subject: "Standup", start: now.addingTimeInterval(600), end: now.addingTimeInterval(2400))
        #expect(NextMeetingIntent.summary(of: event, now: now).hasPrefix("Standup at "))
        #expect(NextMeetingIntent.summary(of: event, now: now).contains("in 10 min"))
        event.start = now.addingTimeInterval(-60)
        event.location = "Room 4"
        #expect(NextMeetingIntent.summary(of: event, now: now).contains("is on now") && NextMeetingIntent.summary(of: event, now: now).hasSuffix("(Room 4)."))
    }

    @Test func indexesUpcomingMeetingsForSpotlight() {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        var past = CalendarEvent(id: "past", subject: "Past", start: now.addingTimeInterval(-7200), end: now.addingTimeInterval(-3600))
        past.location = "x"
        var cancelled = CalendarEvent(id: "cancelled", subject: "Cancelled", start: now.addingTimeInterval(3600), end: now.addingTimeInterval(7200))
        cancelled.isCancelled = true
        let soon = CalendarEvent(id: "soon", subject: "Soon", start: now.addingTimeInterval(3600), end: now.addingTimeInterval(7200))
        let far = CalendarEvent(id: "far", subject: "Far", start: now.addingTimeInterval(60 * 86_400), end: now.addingTimeInterval(60 * 86_400 + 60))
        let items = SpotlightIndex.items(for: [past, cancelled, soon, far], now: now)
        #expect(items.map(\.uniqueIdentifier) == ["soon"])
        #expect(items.first?.attributeSet.title == "Soon")
    }
}

@MainActor
struct InboxTests {
    @Test func readsMessages() throws {
        let json = try CalendarParsingTests.json("""
        {"value":[
          {"@odata.type":"#Microsoft.OutlookServices.EventMessage","Id":"A1","Subject":"Sync","From":{"EmailAddress":{"Name":"Sam","Address":"sam@example.com"}},
           "ToRecipients":[{"EmailAddress":{"Name":"Me","Address":"me@example.com"}}],"CcRecipients":[],
           "ReceivedDateTime":"2026-05-04T08:00:00Z","BodyPreview":"When: Monday","IsRead":false,"HasAttachments":true,"Importance":"High",
           "WebLink":"https://outlook.office.com/owa/?ItemID=1"},
          {"Id":"A2","Subject":null,"ReceivedDateTime":"2026-05-04T07:00:00Z"},
          {"Subject":"No id"}
        ]}
        """)
        let messages = json["value"].array.compactMap(OutlookMailService.message)
        #expect(messages.map(\.id) == ["A1", "A2"])
        let first = try #require(messages.first)
        #expect(first.isMeetingMessage && !first.isRead && first.hasAttachments && first.isImportant)
        #expect(first.sender == "Sam" && first.to.first?.email == "me@example.com")
        #expect(first.received == SchedulingTests.start)
        #expect(messages[1].subject == "(No subject)" && messages[1].sender == "(No sender)" && messages[1].isRead)
    }

    @Test func buildsInboxSearchReplyAndDeleteRequests() async throws {
        var requests: [URLRequest] = []
        let client = M365Client(tokens: ClientTests.FakeTokens()) { request in
            requests.append(request)
            let isDraft = request.url!.path.contains("createreply")
            return ClientTests.response(request.url!, 200, isDraft ? #"{"Id":"D1","Body":{"Content":"<html><body dir=\"ltr\"><hr>Original</body></html>"}}"# : #"{"value":[]}"#)
        }
        let service = OutlookMailService(client: client)
        _ = try await service.messages(search: "", limit: 25)
        _ = try await service.messages(search: "road \"map\"", limit: 5)
        let message = MailMessage(id: "A/1=", subject: "x", received: Date())
        try await service.reply(to: message, html: "<b>Thanks</b>", all: true)
        try await service.delete(message)
        try await service.setRead(false, message: message)

        let urls = requests.map { $0.url!.absoluteString }
        #expect(urls[0].contains("/me/mailfolders/inbox/messages?$top=25") && urls[0].contains("$orderby=ReceivedDateTime"))
        #expect(urls[1].contains("/me/messages?$search=%22road%20%20map%20%22&$top=5"))
        // A reply is drafted (with the original quoted), given the formatted text, then sent.
        #expect(urls[2] == "https://outlook.example/api/v2.0/me/messages/A%2F1%3D/createreplyall" && requests[2].httpMethod == "POST")
        #expect(urls[3] == "https://outlook.example/api/v2.0/me/messages/D1" && requests[3].httpMethod == "PATCH")
        let patchedBody = try JSON(data: try #require(requests[3].httpBody))
        #expect(patchedBody["Body"]["Content"].string == "<html><body dir=\"ltr\"><b>Thanks</b><br><hr>Original</body></html>")
        #expect(urls[4] == "https://outlook.example/api/v2.0/me/messages/D1/send")
        let moved = try JSON(data: try #require(requests[5].httpBody))
        #expect(urls[5].hasSuffix("/move") && moved["DestinationId"].string == "DeletedItems")
        let patched = try JSON(data: try #require(requests[6].httpBody))
        #expect(requests[6].httpMethod == "PATCH" && patched["IsRead"].bool == false)
        #expect(OutlookMailService.inserting("<p>Hi</p>", into: "Plain") == "<p>Hi</p><br>Plain")
    }

    @Test func tracksUnreadAndSelection() async throws {
        let store = MailStore(source: DemoMailSource(), people: nil, defaults: MailTests.defaults())
        await store.loadMessages()
        #expect(store.messages.count == 5 && store.unreadCount == 2 && store.invitations.count == 1)
        let first = try #require(store.messages.first)
        store.selectedMessageID = first.id
        await store.setRead(true, first)
        #expect(store.unreadCount == 1 && store.selectedMessage?.isRead == true)
        try await store.delete(first)
        #expect(store.messages.count == 4 && store.selectedMessageID == nil)
    }
}

@MainActor
struct WidgetTests {
    @Test func picksWhatWidgetsShow() {
        let calendar = RecurrenceAndConflictTests.newYork
        let noon = calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 12))!
        func event(_ id: String, _ startHours: Double, _ hours: Double, change: (inout CalendarEvent) -> Void = { _ in }) -> CalendarEvent {
            var e = CalendarEvent(id: id, subject: id, start: noon.addingTimeInterval(startHours * 3600), end: noon.addingTimeInterval((startHours + hours) * 3600))
            change(&e)
            return e
        }
        let shared = AppModel.widgetEvents(from: [
            event("over", -3, 1), event("now", -0.5, 1) { $0.categories = ["Work"] }, event("later", 2, 1),
            event("declined", 1, 1) { $0.response = "Declined" }, event("cancelled", 1, 1) { $0.isCancelled = true },
            event("nextWeek", 24 * 7, 1),
        ], categories: ["work": "Preset4"], now: noon)
        #expect(shared.map(\.id) == ["now", "later"])
        #expect(shared.first?.color == Palette.presets[4] && shared.last?.color == Palette.defaultEvent)

        #expect(SharedSchedule.next(in: shared, at: noon, calendar: calendar)?.id == "now")
        #expect(SharedSchedule.next(in: shared, at: noon.addingTimeInterval(3600), calendar: calendar)?.id == "later")
        #expect(SharedSchedule.next(in: shared, at: noon.addingTimeInterval(4 * 3600), calendar: calendar) == nil)
        #expect(SharedSchedule.remaining(in: shared, on: noon.addingTimeInterval(3600), calendar: calendar).map(\.id) == ["later"])
    }
}

@MainActor
struct PresenceTests {
    @Test func readsTeamsPresence() throws {
        let json = try CalendarParsingTests.json("""
        [{"mri":"8:orgid:AAAAAAAA-1111-2222-3333-444444444444","presence":{"availability":"Busy","activity":"InAMeeting"},"status":20000},
         {"mri":"8:orgid:bbbbbbbb-1111-2222-3333-444444444444","presence":{"availability":"AvailableIdle","activity":"Available"}},
         {"mri":"8:orgid:cccccccc-1111-2222-3333-444444444444","status":40400},
         {"presence":{"availability":"Away"}}]
        """)
        let found = OutlookPeopleService.presence(json)
        #expect(found.count == 2)
        #expect(found["aaaaaaaa-1111-2222-3333-444444444444"] == Presence(availability: .busy, activity: "InAMeeting"))
        #expect(found["aaaaaaaa-1111-2222-3333-444444444444"]?.title == "In a meeting")
        #expect(found["bbbbbbbb-1111-2222-3333-444444444444"]?.availability == .available)
        #expect(Presence(availability: .init("DoNotDisturb")).title == "Do not disturb")
        #expect(Presence.Availability("something new") == .unknown)
    }

    @Test func routesPresenceTokensAndAsksTheRightService() async throws {
        let bearer = "Bearer " + (try TokenTests.token(["aud": "https://presence.teams.microsoft.com"]))
        #expect(TokenClassifier.resource(forRequest: URL(string: "https://teams.cloud.microsoft/ups/global/v1/presence/getpresence"), bearer: bearer) == .presence)
        #expect(TokenClassifier.resource(forRequest: URL(string: "https://teams.cloud.microsoft/ups/global/v1/presence/getpresence"), bearer: "Bearer opaque") == .presence)

        var captured: URLRequest?
        let client = M365Client(tokens: ClientTests.FakeTokens()) { request in
            captured = request
            return ClientTests.response(request.url!, 200, #"[{"mri":"8:orgid:id-1","presence":{"availability":"Away"}}]"#)
        }
        let found = try await OutlookPeopleService(client: client).presence(for: ["id-1"])
        let request = try #require(captured)
        #expect(request.httpMethod == "POST" && request.url?.absoluteString == "https://teams.cloud.microsoft/ups/global/v1/presence/getpresence")
        #expect(try JSON(data: try #require(request.httpBody)).array.first?["mri"].string == "8:orgid:id-1")
        #expect(found["id-1"]?.availability == .away)
    }
}

@MainActor
struct UndoAndWordingTests {
    @Test func fillsInAndLearnsRunningLateWording() {
        #expect(AppModel.lateMessage(minutes: 10, template: AppModel.defaultLateTemplate) == "I'm running about 10 minutes late. Sorry for the delay.")
        #expect(AppModel.lateMessage(minutes: 5, template: "Back in {minutes}. {minutes} min, promise.") == "Back in 5. 5 min, promise.")
        // Saving what was typed for one delay makes it fit any delay, without touching other numbers.
        #expect(AppModel.lateTemplate(from: "Stuck in traffic, 15 minutes out. Room 150.", minutes: 15) == "Stuck in traffic, {minutes} minutes out. Room 150.")
        #expect(AppModel.lateTemplate(from: "On my way", minutes: 5) == "On my way")
    }

    @Test func deletedMailCanBePutBack() async throws {
        let store = MailStore(source: DemoMailSource(), people: nil, defaults: MailTests.defaults())
        await store.loadMessages()
        let first = try #require(store.messages.first)
        let deletedID = try #require(try await store.delete(first))
        #expect(store.messages.count == 4)
        try await store.restore(deletedID: deletedID)
        #expect(store.messages.count == 5 && store.messages.first?.id == first.id)
    }

    @Test func undoCancelsADelayedAction() async throws {
        let model = AppModel()
        var ran = 0
        model.afterUndoDelay("Declining…") { ran += 1 }
        #expect(model.notice == "Declining…" && model.undo != nil)
        model.performUndo()
        #expect(model.notice == nil && model.undo == nil)
        try await Task.sleep(for: .seconds(AppModel.undoSeconds + 0.5))
        #expect(ran == 0)

        // A plain notice afterwards has nothing to undo.
        model.announce("Moved") { ran += 100 }
        model.notice = "Done."
        #expect(model.undo == nil)
    }
}
