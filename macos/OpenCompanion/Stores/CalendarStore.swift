import Observation
import os
import SwiftUI

@Observable
final class CalendarStore {
    var selectedDay = Date().startOfDay {
        didSet { if selectedDay != oldValue { Task { await ensure() } } }
    }
    private(set) var events: [CalendarEvent] = [] {
        didSet { conflicts = CalendarEvent.conflicts(in: events) }
    }
    /// Your working hours from Outlook; a 9-to-5-ish default until they load.
    private(set) var workingHours = WorkingHours()
    /// Called on every clock tick (about twice a minute), after `now` is updated.
    @ObservationIgnored var onTick: (() -> Void)?
    /// For each loaded event that overlaps another, the subjects it clashes with.
    private(set) var conflicts: [String: [String]] = [:]
    private(set) var categories: [String: String] = [:]
    private(set) var isLoading = false
    private(set) var hasLoaded = false
    private(set) var error: String?
    /// Refreshed every half minute so "now" lines and countdowns keep moving.
    private(set) var now = Date()
    /// Shifts the store's idea of "now"; used only to stage screenshots at a lively time of day.
    @ObservationIgnored var clockOffset: TimeInterval = 0 {
        didSet { now = Date().addingTimeInterval(clockOffset) }
    }
    /// Bumped whenever events may have changed on the server, so other lists know to reload.
    private(set) var revision = 0

    /// Days known to have something scheduled, for marking dates in the month picker.
    private(set) var busyDays: Set<Date> = []
    @ObservationIgnored private var busyMonths: [Date: Int] = [:]

    var query = "" {
        didSet { if query != oldValue { Task { await runSearch() } } }
    }
    /// Events matching `query`; nil while the search is still loading.
    private(set) var searchResults: [CalendarEvent]?

    /// Called after every successful load, with all loaded events.
    @ObservationIgnored var onEventsLoaded: (([CalendarEvent]) -> Void)?

    @ObservationIgnored private let source: any CalendarSource
    @ObservationIgnored private var range: DateInterval?
    @ObservationIgnored private var loadedAt = Date.distantPast
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var searchPool: [CalendarEvent]?
    @ObservationIgnored private var details: [String: EventDetail] = [:]
    @ObservationIgnored private var ticker: Task<Void, Never>?

    /// Counts and errors only; nothing from the calendar itself is logged.
    private static let log = Logger(subsystem: "io.github.opencalendarcompanion.OpenCompanion", category: "calendar")

    init(source: any CalendarSource) { self.source = source }

    /// Starts the clock and periodic refresh. Safe to call more than once.
    func start() {
        guard ticker == nil else { return }
        ticker = Task { [weak self] in
            await self?.ensure()
            if let hours = try? await self?.source.workingHours() { self?.workingHours = hours }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self else { return }
                self.now = Date().addingTimeInterval(self.clockOffset)
                self.onTick?()
                if Date().timeIntervalSince(self.loadedAt) > 5 * 60 { await self.ensure(force: true) }
            }
        }
    }

    /// Loads the weeks around the selected day unless they're already loaded.
    func ensure(force: Bool = false) async {
        let weekStart = selectedDay.startOfWeek
        let need = DateInterval(start: weekStart, end: weekStart.adding(days: 15))
        let covered = range.map { $0.start <= need.start && $0.end >= need.end } ?? false
        if covered && !force { return }

        let wanted = DateInterval(start: weekStart.adding(days: -7), end: weekStart.adding(days: 35))
        generation += 1
        let mine = generation
        isLoading = true
        defer { if mine == generation { isLoading = false } }
        do {
            let data = try await source.load(from: wanted.start, to: wanted.end)
            guard mine == generation else { return }
            range = wanted
            events = data.events
            categories = data.categories
            loadedAt = Date()
            hasLoaded = true
            error = nil
            now = Date()
            Self.log.info("Loaded \(data.events.count, privacy: .public) events and \(data.categories.count, privacy: .public) categories")
            onEventsLoaded?(events)
        } catch {
            guard mine == generation else { return }
            Self.log.error("Calendar load failed: \(error.localizedDescription, privacy: .public)")
            self.error = error.localizedDescription
        }
    }

    func refresh() async {
        details.removeAll()
        revision += 1
        searchPool = nil
        await ensure(force: true)
        if !query.isEmpty { await runSearch() }
    }

    /// Forgets everything, for when the account changes.
    func reset() {
        generation += 1
        events = []
        categories = [:]
        range = nil
        hasLoaded = false
        revision += 1
        details.removeAll()
        searchPool = nil
        searchResults = nil
    }

    // MARK: Queries

    func events(on day: Date) -> [CalendarEvent] {
        Self.events(events, on: day)
    }

    static func events(_ list: [CalendarEvent], on day: Date) -> [CalendarEvent] {
        let start = day.startOfDay, end = start.adding(days: 1)
        // An all-day event ends at midnight of the following day; don't show it there too.
        return list.filter { $0.start < end && $0.end > start && !($0.isAllDay && $0.end == start) }
    }

    func isBusy(_ day: Date) -> Bool {
        events(on: day).contains { !$0.isCancelled }
    }

    /// The meeting happening now, or else the next one today.
    var upNext: CalendarEvent? {
        events
            .filter { !$0.isAllDay && !$0.isCancelled && !$0.isDeclined && $0.showAs != "Free" && $0.end > now && $0.start.isSameDay(as: now) }
            .min { $0.start < $1.start }
    }

    func color(for event: CalendarEvent) -> Color {
        Palette.eventColor(preset: event.category.flatMap { categories[$0.lowercased()] })
    }

    /// The freshest copy of an event, which may have changed since it was selected.
    func current(_ event: CalendarEvent) -> CalendarEvent {
        events.first { $0.id == event.id } ?? searchPool?.first { $0.id == event.id } ?? event
    }

    // MARK: Search

    private func runSearch() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else {
            searchResults = nil
            return
        }
        if searchPool == nil {
            searchResults = nil
            let today = Date().startOfDay
            guard let data = try? await source.load(from: today.adding(days: -30), to: today.adding(days: 90)) else {
                if query.trimmingCharacters(in: .whitespaces) == text { searchResults = [] }
                return
            }
            searchPool = data.events
        }
        // The query may have changed while the pool was loading.
        let latest = query.trimmingCharacters(in: .whitespaces)
        guard !latest.isEmpty else { return }
        searchResults = (searchPool ?? []).filter { event in
            [event.subject, event.location, event.organizer, event.preview].contains { $0?.localizedCaseInsensitiveContains(latest) == true }
        }
    }

    // MARK: Details and responses

    func detail(for event: CalendarEvent) async throws -> EventDetail {
        if let cached = details[event.id] { return cached }
        let detail = try await source.detail(for: event)
        details[event.id] = detail
        return detail
    }

    func respond(to event: CalendarEvent, with response: MeetingResponse, notifyOrganizer: Bool) async throws {
        let outcome = await respond(to: [event], with: response, options: ResponseOptions(notifyOrganizer: notifyOrganizer))
        if let failure = outcome.failures.first { throw HTTPError(status: 0, message: failure.reason) }
    }

    /// Responds to each invitation in turn, carrying on past failures. `progress` is called
    /// with the number finished so far.
    func respond(to events: [CalendarEvent], with response: MeetingResponse, options: ResponseOptions,
                 progress: ((Int) -> Void)? = nil) async -> ResponseOutcome {
        var outcome = ResponseOutcome()
        let targets = Self.responseTargets(events, wholeSeries: options.wholeSeries)
        for (index, target) in targets.enumerated() {
            do {
                try await source.respond(toEventID: target.id, with: response, comment: options.comment, notifyOrganizer: options.notifyOrganizer)
                outcome.succeeded += 1
            } catch {
                outcome.failures.append((target.subject, error.localizedDescription))
            }
            progress?(index + 1)
        }
        details.removeAll()
        searchPool = nil
        revision += 1
        await ensure(force: true)
        return outcome
    }

    /// The events to answer: only ones that can be answered, and each series once when
    /// answering whole series.
    static func responseTargets(_ events: [CalendarEvent], wholeSeries: Bool) -> [(id: String, subject: String)] {
        var seen = Set<String>()
        return events.filter(\.canRespond).compactMap { event in
            let id = wholeSeries ? (event.seriesMasterID ?? event.id) : event.id
            return seen.insert(id).inserted ? (id, event.subject) : nil
        }
    }

    func freeBusy(for emails: [String], from start: Date, to end: Date, slotMinutes: Int = 30, ignoring event: CalendarEvent?) async throws -> FreeBusy {
        try await source.freeBusy(for: emails, from: start, to: end, slotMinutes: slotMinutes,
                                  ignoring: event.map { DateInterval(start: $0.start, end: $0.end) })
    }

    /// Moves a meeting you organize, then reloads so every view shows the new time.
    func reschedule(_ event: CalendarEvent, start: Date, end: Date) async throws {
        try await source.reschedule(eventID: event.id, start: start, end: end)
        details[event.id] = nil
        searchPool = nil
        revision += 1
        await ensure(force: true)
    }

    /// Finds which days of the six weeks shown for `month` have something scheduled.
    /// Each month is loaded once, and again after anything changes.
    func loadBusyDays(forMonthContaining month: Date) async {
        let calendar = Calendar.current
        guard let first = calendar.dateInterval(of: .month, for: month)?.start, busyMonths[first] != revision else { return }
        let loadedFor = revision
        let gridStart = first.startOfWeek
        guard let loaded = try? await source.load(from: gridStart, to: gridStart.adding(days: 42)).events else { return }
        busyMonths[first] = loadedFor
        var days = busyDays.filter { $0 < gridStart || $0 >= gridStart.adding(days: 42) }
        days.formUnion(Self.days(coveredBy: loaded, from: gridStart, count: 42))
        busyDays = days
    }

    /// The days, out of `count` starting at `start`, on which at least one live event falls.
    static func days(coveredBy events: [CalendarEvent], from start: Date, count: Int) -> Set<Date> {
        var result = Set<Date>()
        for offset in 0..<count {
            let day = start.adding(days: offset)
            if Self.events(events, on: day).contains(where: { !$0.isCancelled }) { result.insert(day) }
        }
        return result
    }

    /// Runs a change to the calendar, then reloads so every view shows the result.
    private func change(_ work: () async throws -> Void) async throws {
        try await work()
        details.removeAll()
        searchPool = nil
        revision += 1
        await ensure(force: true)
    }

    func update(_ event: CalendarEvent, changes: MeetingChanges) async throws {
        try await change { try await source.update(eventID: event.id, changes: changes) }
    }

    /// Cancels a meeting with other people on it, or simply deletes an event that is only yours.
    /// `wholeSeries` applies it to every meeting of a repeating series.
    func cancel(_ event: CalendarEvent, comment: String, hasAttendees: Bool, wholeSeries: Bool) async throws {
        let id = wholeSeries ? (event.seriesMasterID ?? event.id) : event.id
        try await change {
            if hasAttendees {
                try await source.cancel(eventID: id, comment: comment)
            } else {
                try await source.delete(eventID: id)
            }
        }
    }

    func proposeNewTime(for event: CalendarEvent, start: Date, end: Date, response: MeetingResponse, comment: String) async throws {
        try await change { try await source.proposeNewTime(eventID: event.id, start: start, end: end, response: response, comment: comment) }
    }

    func forward(_ event: CalendarEvent, to recipients: [Recipient], comment: String) async throws {
        try await source.forward(eventID: event.id, to: recipients, comment: comment)
    }

    /// A colleague's calendar, as far as they share it with you.
    func events(of email: String, from start: Date, to end: Date) async throws -> [CalendarEvent] {
        try await source.events(of: email, from: start, to: end)
    }

    @ObservationIgnored private var roomList: Task<[Recipient], Error>?

    /// Your organization's meeting rooms, loaded once.
    func rooms() async throws -> [Recipient] {
        if let roomList { return try await roomList.value }
        let task = Task { [source] in try await source.rooms() }
        roomList = task
        do { return try await task.value } catch {
            roomList = nil
            throw error
        }
    }

    /// Creates a meeting and sends its invitations, then reloads.
    func create(_ meeting: NewMeeting) async throws {
        try await source.create(meeting)
        searchPool = nil
        revision += 1
        await ensure(force: true)
    }

    /// Loads events for any period, without touching what the calendar views show.
    func events(from start: Date, to end: Date) async throws -> [CalendarEvent] {
        try await source.load(from: start, to: end).events
    }
}
