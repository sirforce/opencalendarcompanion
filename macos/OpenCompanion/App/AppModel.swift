import Observation
import os
import SwiftUI
import WidgetKit

enum SidebarItem: String, CaseIterable, Identifiable {
    case day, week, month, agenda, list, inbox, invitations, top, favorites, recent, org

    var id: String { rawValue }
    var isCalendar: Bool { [.day, .week, .month, .agenda, .list].contains(self) }
    var isMail: Bool { self == .inbox || self == .invitations }
    /// Views that need the wide area for the calendar itself.
    var isWide: Bool { self == .week || self == .month }

    var title: String {
        switch self {
        case .day: "Day"
        case .week: "Week"
        case .month: "Month"
        case .agenda: "Agenda"
        case .list: "List"
        case .inbox: "Inbox"
        case .invitations: "Invitations"
        case .top: "Top"
        case .favorites: "Favorites"
        case .recent: "Recent"
        case .org: "My Org"
        }
    }

    var symbol: String {
        switch self {
        case .day: "calendar.day.timeline.left"
        case .week: "calendar"
        case .month: "square.grid.3x3"
        case .agenda: "list.bullet.below.rectangle"
        case .list: "tablecells"
        case .inbox: "tray"
        case .invitations: "envelope.badge"
        case .top: "person.2"
        case .favorites: "star"
        case .recent: "clock"
        case .org: "point.3.connected.trianglepath.dotted"
        }
    }
}

/// What the scheduling dialog was opened for: an existing meeting, or a new one to create.
struct SchedulingRequest: Identifiable {
    let id = UUID()
    var event: CalendarEvent?
    var attendees: [Attendee] = []
    /// Open the full form to change a meeting you organize, rather than just its time.
    var isEditing = false
    var notes = ""
    // For a new meeting:
    var required: [Recipient] = []
    var optional: [Recipient] = []
    var subject = ""
}

/// An answer to one or more invitations, chosen from a menu or a list row.
struct ResponseRequest: Identifiable {
    let id = UUID()
    let response: MeetingResponse
    let events: [CalendarEvent]
    /// Whether it came from the appointments list, which uses that list's options and progress.
    let inList: Bool
}

struct CancelRequest: Identifiable {
    let event: CalendarEvent
    /// People invited other than you.
    let attendeeCount: Int
    var id: String { event.id }
}

/// Everything the windows and the menu bar item share.
@Observable
final class AppModel {
    /// The model the app's windows use, also reached by Shortcuts and Focus filters.
    static let shared = AppModel()
    static let autoJoinKey = "autoJoinMeetings"
    static let confirmResponsesKey = "confirmResponses"
    static let repositoryURL = URL(string: "https://github.com/sirforce/opencalendarcompanion")!

    let isDemo: Bool
    /// Nil in demo mode, where nothing signs in.
    let auth: OWATokenProvider?
    let calendar: CalendarStore
    let people: PeopleStore
    let mail: MailStore
    let appointments: AppointmentList
    let updater: AppUpdater

    var section: SidebarItem {
        didSet { defaults.set(section.rawValue, forKey: "section") }
    }
    var selectedEvent: CalendarEvent?
    /// The meeting whose free/busy and reschedule dialog is open, with who is invited.
    var scheduling: SchedulingRequest?
    /// The meeting being cancelled or deleted, awaiting confirmation.
    var cancelling: CancelRequest?
    /// The meeting the Running Late dialog is open for.
    var lateFor: CalendarEvent?
    /// A response from a menu or list row, waiting to be confirmed.
    var pendingResponse: ResponseRequest?
    /// The mail message being forwarded.
    var forwardingMail: MailMessage?
    /// A message opened on its own, from a meeting's related mail.
    var readingMail: MailMessage?
    /// The invitation being forwarded.
    var forwarding: CalendarEvent?
    /// A short confirmation shown briefly at the bottom of the window.
    var notice: String? {
        didSet {
            // A plain notice replaces whatever could be undone before it.
            if !settingUndoableNotice { undo = nil }
            guard let shown = notice else { return }
            let seconds = undo == nil ? 4.0 : Self.undoSeconds
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                if notice == shown {
                    notice = nil
                    undo = nil
                }
            }
        }
    }
    /// What the Undo button on the current notice does, when it has one.
    private(set) var undo: (() -> Void)?
    @ObservationIgnored private var settingUndoableNotice = false
    /// How long an action can be taken back.
    static let undoSeconds = 6.0

    /// Shows a notice with an Undo button.
    func announce(_ text: String, undo action: @escaping () -> Void) {
        settingUndoableNotice = true
        undo = action
        notice = text
        settingUndoableNotice = false
    }

    func performUndo() {
        let action = undo
        undo = nil
        notice = nil
        action?()
    }

    /// Announces something that is about to happen and does it a few seconds later, unless Undo
    /// is clicked first. Used for things that can't be taken back once sent.
    func afterUndoDelay(_ text: String, perform action: @escaping () -> Void) {
        let pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.undoSeconds))
            guard !Task.isCancelled else { return }
            self?.delayed.removeAll { $0.isCancelled }
            action()
        }
        delayed.append(pending)
        announce(text) { pending.cancel() }
    }
    @ObservationIgnored private var delayed: [Task<Void, Never>] = []

    /// A problem from a menu action, shown as an alert.
    var actionError: String?
    /// People opened one from another; the last one is shown.
    var personPath: [Person] = []

    /// Opens the main window when it has been closed. Set by the menu bar item.
    @ObservationIgnored var openMainWindow: (() -> Void)?
    /// Opens a new message window. Set by the menu bar item and the main window.
    @ObservationIgnored var openCompose: ((ComposeSeed) -> Void)?

    @ObservationIgnored private var notifier: MeetingNotifier?
    @ObservationIgnored private let defaults: UserDefaults
    /// The signed-in connection to Microsoft 365; nil in demo mode.
    @ObservationIgnored private(set) var client: M365Client?

    init() {
        let arguments = ProcessInfo.processInfo.arguments
        let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        isDemo = arguments.contains("--demo") || isTesting
        // Demo and test runs keep what they save (favorites, remembered recipients, list
        // settings) in a store of their own, so sample data can never show up in real use.
        let defaults = isDemo ? (UserDefaults(suiteName: "io.github.opencalendarcompanion.OpenCompanion.demo") ?? .standard) : .standard
        self.defaults = defaults
        section = defaults.string(forKey: "section").flatMap(SidebarItem.init) ?? .day

        if isDemo {
            auth = nil
            calendar = CalendarStore(source: DemoCalendarSource())
            people = PeopleStore(source: DemoPeopleSource(), defaults: defaults)
            mail = MailStore(source: DemoMailSource(), people: people, defaults: defaults)
        } else {
            let provider = OWATokenProvider()
            let client = M365Client(tokens: provider)
            auth = provider
            self.client = client
            calendar = CalendarStore(source: OutlookCalendarService(client: client))
            people = PeopleStore(source: OutlookPeopleService(client: client))
            mail = MailStore(source: OutlookMailService(client: client), people: people, discardingSampleData: true)
            let notifier = MeetingNotifier()
            self.notifier = notifier
            calendar.onEventsLoaded = { events in
                notifier.schedule(for: events)
                SpotlightIndex.update(with: events)
            }
        }
        appointments = AppointmentList(store: calendar, defaults: defaults)
        updater = AppUpdater(enabled: !isDemo && !isTesting)
        auth?.onAccountChanged = { [weak self] in self?.accountChanged() }
        if !isDemo {
            // Chain on to the hook set above, now that every property exists.
            let earlier = calendar.onEventsLoaded
            calendar.onEventsLoaded = { [weak self] events in
                earlier?(events)
                self?.shareWithWidgets(events)
            }
        }
        auth?.onSignInCompleted = { [weak self] in self?.showMainWindow() }
        if !isTesting {
            calendar.onTick = { [weak self] in self?.autoJoinIfDue() }
            calendar.start()
            applyGlobalShortcuts()
        }
        #if DEBUG
        if DebugSnapshots.isRequested { Task { await DebugSnapshots.run(self) } }
        if DebugSnapshots.isProbeRequested { Task { await DebugSnapshots.probeFreeBusy(self) } }
        #endif
    }

    private func accountChanged() {
        selectedEvent = nil
        personPath = []
        calendar.reset()
        people.reset()
        mail.resetMessages()
        Task { await calendar.ensure(force: true) }
    }

    /// Brings the main window forward, reopening it if it was closed.
    func showMainWindow() {
        NSApp.activate()
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.contains("main") == true }) {
            window.makeKeyAndOrderFront(nil)
        } else {
            openMainWindow?()
        }
    }

    /// Starts a new message in the app's own compose window.
    func compose(to: [Recipient] = [], cc: [Recipient] = [], subject: String = "") {
        NSApp.activate()
        openCompose?(ComposeSeed(recipients: RecipientSet(to: to, cc: cc), subject: subject))
    }

    func compose(toAddress email: String?, name: String = "", subject: String = "") {
        compose(to: email.flatMap { Recipient.isValid($0) ? [Recipient(name: name, email: $0)] : nil } ?? [], subject: subject)
    }

    // MARK: Meeting actions

    /// Everyone on a meeting other than you and any rooms: organizer and required attendees
    /// first, then optional ones.
    static func participants(of event: CalendarEvent, attendees: [Attendee], excluding me: String?) -> (required: [Recipient], optional: [Recipient]) {
        var seen = Set([me?.lowercased()].compactMap { $0 })
        func recipients(_ list: [Attendee]) -> [Recipient] {
            list.compactMap { attendee in
                guard let email = attendee.email, Recipient.isValid(email), seen.insert(email.lowercased()).inserted else { return nil }
                return Recipient(name: attendee.name, email: email)
            }
        }
        let organizer = event.isOrganizer ? [] : [Attendee(name: event.organizer ?? "", email: event.organizerEmail, type: "Required", response: "None")]
        let required = recipients(organizer + attendees.filter { $0.type == "Required" })
        return (required, recipients(attendees.filter { $0.type == "Optional" }))
    }

    private var myAddress: String? { auth?.account ?? (isDemo ? "you@example.com" : nil) }

    /// Loads who is on a meeting, then runs `action` with them. Used by menu commands, which
    /// start from an event that hasn't had its attendees loaded yet.
    private func withParticipants(of event: CalendarEvent, _ action: @escaping ([Attendee], (required: [Recipient], optional: [Recipient])) -> Void) {
        Task {
            do {
                let detail = try await calendar.detail(for: event)
                action(detail.attendees, Self.participants(of: event, attendees: detail.attendees, excluding: myAddress))
            } catch {
                actionError = "Couldn't load who is on “\(event.subject)”. \(error.localizedDescription)"
            }
        }
    }

    /// Opens the free/busy dialog, where a meeting you organize can also be moved.
    func schedule(_ event: CalendarEvent, attendees: [Attendee]? = nil) {
        showMainWindow()
        if let attendees {
            scheduling = SchedulingRequest(event: event, attendees: attendees)
        } else {
            withParticipants(of: event) { [weak self] attendees, _ in
                self?.scheduling = SchedulingRequest(event: event, attendees: attendees)
            }
        }
    }

    /// Opens the form to change a meeting you organize: title, people, place, notes and time.
    func edit(_ event: CalendarEvent) {
        showMainWindow()
        Task {
            do {
                let detail = try await calendar.detail(for: event)
                // You are the organizer, not an invitee, even if a service lists you among the attendees.
                let me = myAddress?.lowercased()
                let others = detail.attendees.filter { $0.email == nil || $0.email?.lowercased() != me }
                scheduling = SchedulingRequest(event: event, attendees: others, isEditing: true, notes: detail.body)
            } catch {
                actionError = "Couldn't open “\(event.subject)” for editing. \(error.localizedDescription)"
            }
        }
    }

    /// Asks before cancelling a meeting you organize, or deleting an event that is only yours.
    func cancel(_ event: CalendarEvent) {
        showMainWindow()
        withParticipants(of: event) { [weak self] _, people in
            self?.cancelling = CancelRequest(event: event, attendeeCount: people.required.count + people.optional.count)
        }
    }

    func deleteMail(_ message: MailMessage) {
        Task {
            do {
                let deletedID = try await mail.delete(message)
                if readingMail?.id == message.id { readingMail = nil }
                guard let deletedID else {
                    notice = "Moved to Deleted Items."
                    return
                }
                announce("Moved “\(message.subject)” to Deleted Items.") { [weak self] in
                    Task {
                        do {
                            try await self?.mail.restore(deletedID: deletedID)
                            self?.notice = "Put back in the inbox."
                        } catch {
                            self?.actionError = "Couldn't put the message back. It is in Deleted Items. \(error.localizedDescription)"
                        }
                    }
                }
            } catch {
                actionError = "Couldn't delete the message. \(error.localizedDescription)"
            }
        }
    }

    func forward(_ event: CalendarEvent) {
        showMainWindow()
        forwarding = event
    }

    enum LateAudience { case organizer, everyone }

    static let lateTemplateKey = "runningLateMessage"
    static let defaultLateTemplate = "I'm running about {minutes} minutes late. Sorry for the delay."

    /// Your saved wording for running late, with `{minutes}` standing for the number.
    static var lateTemplate: String {
        let saved = UserDefaults.standard.string(forKey: lateTemplateKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return saved.isEmpty ? defaultLateTemplate : saved
    }

    /// The words sent when running late.
    static func lateMessage(minutes: Int, template: String = lateTemplate) -> String {
        template.replacingOccurrences(of: "{minutes}", with: String(minutes))
    }

    /// Turns a message as typed for one delay into a template that fits any: the number of
    /// minutes becomes `{minutes}` wherever it appears as a whole number.
    static func lateTemplate(from message: String, minutes: Int) -> String {
        // Only the number standing alone: the 15 in "15 minutes", not in "Room 150".
        guard let pattern = try? NSRegularExpression(pattern: "(?<![0-9])\(minutes)(?![0-9])") else { return message }
        return pattern.stringByReplacingMatches(in: message, range: NSRange(message.startIndex..., in: message), withTemplate: "{minutes}")
    }

    /// Opens the Running Late dialog, where the message and who gets it are confirmed before sending.
    func runningLate(for event: CalendarEvent) {
        showMainWindow()
        lateFor = event
    }

    /// Everyone else on a meeting, or nil if that couldn't be loaded.
    func participants(of event: CalendarEvent) async -> (required: [Recipient], optional: [Recipient])? {
        guard let detail = try? await calendar.detail(for: event) else { return (required: [], optional: []) }
        return Self.participants(of: event, attendees: detail.attendees, excluding: myAddress)
    }

    func sendRunningLate(for event: CalendarEvent, to recipients: [Recipient], message text: String) async throws {
        var message = OutgoingMessage()
        message.recipients = RecipientSet(to: recipients)
        message.subject = "Running late: \(event.subject)"
        let paragraphs = text.split(separator: "\n", omittingEmptySubsequences: false).map { "<div>\($0.isEmpty ? "<br>" : HTMLExport.escape(String($0)))</div>" }
        message.html = "<div style=\"\(HTMLExport.wrapperStyle)\">\(paragraphs.joined())</div>"
        try await mail.send(message)
        notice = "Told \(recipients.count == 1 ? recipients[0].label : "\(recipients.count) people") you're running late."
    }

    /// Answers an invitation from a menu or a list row. Asks first unless that has been turned off in Settings.
    func respond(_ response: MeetingResponse, to events: [CalendarEvent], inList: Bool = false) {
        let answerable = events.filter(\.canRespond)
        guard !answerable.isEmpty else { return }
        let request = ResponseRequest(response: response, events: answerable, inList: inList)
        if UserDefaults.standard.object(forKey: Self.confirmResponsesKey) as? Bool ?? true {
            pendingResponse = request
        } else {
            send(request)
        }
    }

    /// Sends an answer after a short pause in which it can be undone: once the organizer has
    /// been told, an answer can't be taken back.
    func send(_ request: ResponseRequest) {
        let what = request.events.count == 1 ? "“\(request.events[0].subject)”" : "\(request.events.count) invitations"
        afterUndoDelay("\(request.response.presentTense) \(what)…") { [weak self] in self?.sendNow(request) }
    }

    private func sendNow(_ request: ResponseRequest) {
        if request.inList {
            Task { await appointments.respond(request.response, to: request.events) }
            return
        }
        let notify = UserDefaults.standard.object(forKey: "notifyOrganizerOnResponse") as? Bool ?? true
        Task {
            let outcome = await calendar.respond(to: request.events, with: request.response, options: ResponseOptions(notifyOrganizer: notify))
            if let failure = outcome.failures.first {
                actionError = "Couldn't send your response to “\(failure.subject)”. \(failure.reason)"
            } else {
                notice = "\(request.response.pastTense) “\(request.events[0].subject)”."
            }
        }
    }

    @ObservationIgnored private var autoJoined: Set<String> = []

    /// Online meetings to open automatically: ones that started within the last minute or
    /// start within the next few seconds, and haven't been opened already.
    static func dueToAutoJoin(_ events: [CalendarEvent], now: Date, alreadyJoined: Set<String>) -> [CalendarEvent] {
        events.filter { event in
            event.joinURL != nil && event.blocksTime && !alreadyJoined.contains(event.id)
                && event.start.timeIntervalSince(now) <= 10 && now.timeIntervalSince(event.start) < 60
        }
    }

    private func autoJoinIfDue() {
        guard UserDefaults.standard.bool(forKey: Self.autoJoinKey) else { return }
        for event in Self.dueToAutoJoin(calendar.events, now: Date(), alreadyJoined: autoJoined) {
            autoJoined.insert(event.id)
            Launcher.join(event.joinURL)
        }
    }

    /// Selects a meeting by its id, for links from Spotlight.
    func openEvent(id: String) {
        guard let event = calendar.events.first(where: { $0.id == id }) else { return }
        calendar.selectedDay = event.start.startOfDay
        show(event)
    }

    /// Hands the next couple of days to the widgets. Does nothing unless the app is signed for sharing.
    private func shareWithWidgets(_ events: [CalendarEvent]) {
        let shared = Self.widgetEvents(from: events, categories: calendar.categories, now: Date())
        guard SharedSchedule.write(shared) else { return }
        Logger(subsystem: "io.github.opencalendarcompanion.OpenCompanion", category: "widgets")
            .info("Shared \(shared.count, privacy: .public) events with the widgets")
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// The events worth showing in a widget: live ones you haven't declined, from now through tomorrow.
    static func widgetEvents(from events: [CalendarEvent], categories: [String: String], now: Date) -> [WidgetEvent] {
        let horizon = now.startOfDay.adding(days: 2)
        return events
            .filter { !$0.isCancelled && !$0.isDeclined && $0.end > now && $0.start < horizon }
            .sorted { $0.start < $1.start }
            .map { event in
                let preset = event.category.flatMap { categories[$0.lowercased()] }
                var color = Palette.defaultEvent
                if let preset, preset.lowercased().hasPrefix("preset"), let index = Int(preset.dropFirst(6)), Palette.presets.indices.contains(index) {
                    color = Palette.presets[index]
                }
                return WidgetEvent(id: event.id, subject: event.subject, start: event.start, end: event.end, isAllDay: event.isAllDay,
                                   location: event.location, joinURL: event.joinURL, color: color)
            }
    }

    /// Joins the meeting that is on now or next today.
    func joinNextMeeting() {
        if let url = calendar.upNext?.joinURL { Launcher.join(url) } else { NSSound.beep() }
    }

    /// Turns the system-wide shortcuts on or off to match the setting.
    func applyGlobalShortcuts() {
        GlobalHotKeys.shared.unregisterAll()
        guard UserDefaults.standard.object(forKey: GlobalHotKeys.enabledKey) as? Bool ?? true else { return }
        GlobalHotKeys.shared.register(id: 1, keyCode: 8) { [weak self] in self?.showMainWindow() }      // C
        GlobalHotKeys.shared.register(id: 2, keyCode: 38) { [weak self] in self?.joinNextMeeting() }    // J
    }

    func emailParticipants(of event: CalendarEvent) {
        withParticipants(of: event) { [weak self] _, people in
            self?.compose(to: people.required, cc: people.optional, subject: event.subject)
        }
    }

    /// Opens the in-app New Meeting form.
    func newMeeting(with required: [Recipient] = [], optional: [Recipient] = [], subject: String = "") {
        showMainWindow()
        scheduling = SchedulingRequest(required: required, optional: optional, subject: subject)
    }

    func newMeeting(withAddress email: String?, name: String = "") {
        newMeeting(with: email.flatMap { Recipient.isValid($0) ? [Recipient(name: name, email: $0)] : nil } ?? [])
    }

    func newMeetingWithParticipants(of event: CalendarEvent) {
        showMainWindow()
        withParticipants(of: event) { [weak self] _, people in
            self?.scheduling = SchedulingRequest(required: people.required, optional: people.optional, subject: event.subject)
        }
    }

    /// Where this account's Outlook on the web lives, for the few links that still open it.
    var outlookWebURL: URL? { URL(string: (auth?.host ?? "https://outlook.office.com") + "/calendar/") }

    func chatWithParticipants(of event: CalendarEvent) {
        withParticipants(of: event) { [weak self] _, people in
            let emails = (people.required + people.optional).map(\.email)
            if emails.isEmpty { self?.actionError = "There is nobody else on “\(event.subject)” to chat with." }
            Launcher.groupChat(with: emails, topic: event.subject)
        }
    }

    /// The meeting's title, time, place and link as plain text, for pasting elsewhere.
    static func summary(of event: CalendarEvent) -> String {
        let day = event.start.formatted(.dateTime.weekday(.wide).month(.wide).day().year())
        var lines = [event.subject, event.isAllDay ? "\(day), all day" : "\(day), \(Formats.timeRange(event))"]
        if let location = event.location { lines.append(location) }
        if let organizer = event.organizer, !event.isOrganizer { lines.append("Organizer: \(organizer)") }
        if let url = event.joinURL { lines.append(url.absoluteString) }
        return lines.joined(separator: "\n")
    }

    // MARK: Navigation

    var searchText: String {
        get { section.isCalendar ? calendar.query : section.isMail ? mail.query : people.query }
        set {
            if section.isCalendar { calendar.query = newValue } else if section.isMail { mail.query = newValue } else { people.query = newValue }
        }
    }

    /// Moves the calendar back or forward by one screenful: a day, a week or a month.
    func step(_ direction: Int) {
        switch section {
        case .week: calendar.selectedDay = calendar.selectedDay.adding(days: 7 * direction)
        case .month: calendar.selectedDay = Calendar.current.date(byAdding: .month, value: direction, to: calendar.selectedDay) ?? calendar.selectedDay
        default: calendar.selectedDay = calendar.selectedDay.adding(days: direction)
        }
    }

    /// Blocks the next free stretch of your working hours as focus time on your calendar.
    func blockFocusTime(minutes: Int) {
        guard let slot = calendar.workingHours.nextFreeSlot(of: Double(minutes * 60), after: Date(), around: calendar.events) else {
            actionError = "There's no free \(Formats.duration(Double(minutes * 60))) in your working hours over the next two weeks."
            return
        }
        var meeting = NewMeeting(subject: "Focus time", start: slot.start, end: slot.end)
        meeting.isTeamsMeeting = false
        meeting.showAs = "Busy"
        Task {
            do {
                try await calendar.create(meeting)
                notice = "Blocked \(slot.start.formatted(.dateTime.weekday(.wide))) \((slot.start..<slot.end).formatted(.interval.hour().minute())) for focus."
            } catch {
                actionError = "Couldn't block focus time. \(error.localizedDescription)"
            }
        }
    }

    func goToToday() {
        calendar.query = ""
        calendar.selectedDay = Date().startOfDay
    }

    func show(_ event: CalendarEvent) {
        if !section.isCalendar || section == .list { section = .day }
        selectedEvent = event
    }

    /// Opens a person's card, switching to People when coming from the calendar.
    func show(_ person: Person, replacingPath: Bool = false) {
        if section.isCalendar || section.isMail {
            section = .top
            personPath = [person]
        } else if replacingPath || personPath.isEmpty {
            personPath = [person]
        } else if personPath.last?.id != person.id {
            personPath.append(person)
        }
    }

    func refresh() {
        people.reset()
        Task { await mail.loadMessages() }
        Task { await calendar.refresh() }
    }

    func signIn() {
        auth?.showSignIn()
        Task { await calendar.ensure(force: true) }
    }

    func switchAccount() {
        guard let auth else { return }
        Task {
            await auth.switchAccount()
            accountChanged()
        }
    }

    /// Re-applies the notification settings after they change.
    func rescheduleNotifications() {
        notifier?.schedule(for: calendar.events)
        if !isDemo { SpotlightIndex.update(with: calendar.events) }
    }
}
