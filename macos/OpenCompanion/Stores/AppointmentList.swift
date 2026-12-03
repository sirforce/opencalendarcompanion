import Foundation
import Observation

/// The sortable, filterable list of appointments, and responding to invitations from it.
/// Sort order, filter, period and response options are remembered between launches.
@Observable
final class AppointmentList {
    enum Period: String, CaseIterable, Identifiable {
        case next7, next30, next90, past30

        var id: String { rawValue }
        var title: String {
            switch self {
            case .next7: "Next 7 Days"
            case .next30: "Next 30 Days"
            case .next90: "Next 90 Days"
            case .past30: "Past 30 Days"
            }
        }

        func interval(from now: Date) -> DateInterval {
            let today = now.startOfDay
            switch self {
            case .next7: return DateInterval(start: today, end: today.adding(days: 7))
            case .next30: return DateInterval(start: today, end: today.adding(days: 30))
            case .next90: return DateInterval(start: today, end: today.adding(days: 90))
            case .past30: return DateInterval(start: today.adding(days: -30), end: today.adding(days: 1))
            }
        }
    }

    enum Filter: String, CaseIterable, Identifiable {
        case all, needsResponse, accepted, tentative, declined, organizer, cancelled

        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: "All Appointments"
            case .needsResponse: "Not Responded"
            case .accepted: "Accepted"
            case .tentative: "Tentative"
            case .declined: "Declined"
            case .organizer: "Organized by Me"
            case .cancelled: "Cancelled"
            }
        }
        var symbol: String {
            switch self {
            case .all: "calendar"
            case .needsResponse: "envelope.badge"
            case .accepted: "checkmark.circle"
            case .tentative: "questionmark.circle"
            case .declined: "xmark.circle"
            case .organizer: "person.crop.circle.badge.checkmark"
            case .cancelled: "calendar.badge.minus"
            }
        }

        func matches(_ event: CalendarEvent) -> Bool {
            switch self {
            case .all: true
            case .needsResponse: event.needsResponse
            case .accepted: event.canRespond && event.response == "Accepted"
            case .tentative: event.canRespond && event.response == "TentativelyAccepted"
            case .declined: event.canRespond && event.response == "Declined"
            case .organizer: event.isOrganizer && !event.isCancelled
            case .cancelled: event.isCancelled
            }
        }
    }

    /// The columns the table can be sorted by, under the names they are remembered as.
    enum SortKey: String, CaseIterable {
        case start, subject, organizer, location, response, duration

        func comparator(_ order: SortOrder) -> KeyPathComparator<CalendarEvent> {
            switch self {
            case .start: KeyPathComparator(\.start, order: order)
            case .subject: KeyPathComparator(\.subject, order: order)
            case .organizer: KeyPathComparator(\.organizerName, order: order)
            case .location: KeyPathComparator(\.locationName, order: order)
            case .response: KeyPathComparator(\.responseRank, order: order)
            case .duration: KeyPathComparator(\.duration, order: order)
            }
        }

        init?(_ comparator: KeyPathComparator<CalendarEvent>) {
            let keyPath = comparator.keyPath
            if keyPath == \CalendarEvent.start { self = .start }
            else if keyPath == \CalendarEvent.subject { self = .subject }
            else if keyPath == \CalendarEvent.organizerName { self = .organizer }
            else if keyPath == \CalendarEvent.locationName { self = .location }
            else if keyPath == \CalendarEvent.responseRank { self = .response }
            else if keyPath == \CalendarEvent.duration { self = .duration }
            else { return nil }
        }
    }

    var period: Period { didSet { defaults.set(period.rawValue, forKey: "appointmentPeriod") } }
    var filter: Filter {
        didSet {
            defaults.set(filter.rawValue, forKey: "appointmentFilter")
            selection = []
        }
    }
    var sortOrder: [KeyPathComparator<CalendarEvent>] {
        didSet {
            guard let first = sortOrder.first, let key = SortKey(first) else { return }
            defaults.set(key.rawValue, forKey: "appointmentSortKey")
            defaults.set(first.order == .forward, forKey: "appointmentSortAscending")
        }
    }
    var selection: Set<CalendarEvent.ID> = []
    var options: ResponseOptions {
        didSet {
            defaults.set(options.notifyOrganizer, forKey: "appointmentNotifyOrganizer")
            defaults.set(options.wholeSeries, forKey: "appointmentWholeSeries")
        }
    }

    private(set) var events: [CalendarEvent] = [] {
        didSet { conflicts = CalendarEvent.conflicts(in: events) }
    }
    /// For each listed event that overlaps another, the subjects it clashes with.
    private(set) var conflicts: [String: [String]] = [:]
    private(set) var hasLoaded = false
    private(set) var isLoading = false
    private(set) var error: String?
    /// Set while responses are being sent: how many are done, out of how many.
    private(set) var progress: (done: Int, total: Int)?
    /// A summary of the last batch of responses.
    var resultMessage: String?

    @ObservationIgnored private let store: CalendarStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var generation = 0

    init(store: CalendarStore, defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        period = defaults.string(forKey: "appointmentPeriod").flatMap(Period.init) ?? .next30
        filter = defaults.string(forKey: "appointmentFilter").flatMap(Filter.init) ?? .all
        let key = defaults.string(forKey: "appointmentSortKey").flatMap(SortKey.init) ?? .start
        let ascending = defaults.object(forKey: "appointmentSortAscending") as? Bool ?? true
        sortOrder = [key.comparator(ascending ? .forward : .reverse)]
        options = ResponseOptions(notifyOrganizer: defaults.object(forKey: "appointmentNotifyOrganizer") as? Bool ?? true,
                                  wholeSeries: defaults.bool(forKey: "appointmentWholeSeries"))
    }

    func load() async {
        generation += 1
        let mine = generation
        isLoading = true
        defer { if mine == generation { isLoading = false } }
        let interval = period.interval(from: Date())
        do {
            let loaded = try await store.events(from: interval.start, to: interval.end)
            guard mine == generation else { return }
            events = loaded
            hasLoaded = true
            error = nil
            selection.formIntersection(Set(loaded.map(\.id)))
        } catch {
            guard mine == generation else { return }
            self.error = error.localizedDescription
        }
    }

    func count(for filter: Filter) -> Int { events.count { filter.matches($0) } }

    /// The rows to show: filtered, matching the search text, in the chosen order.
    func rows(matching query: String) -> [CalendarEvent] {
        let text = query.trimmingCharacters(in: .whitespaces)
        return events
            .filter { filter.matches($0) }
            .filter { event in
                text.isEmpty || [event.subject, event.location, event.organizer, event.preview].contains { $0?.localizedCaseInsensitiveContains(text) == true }
            }
            .sorted(using: sortOrder)
    }

    func events(withIDs ids: Set<CalendarEvent.ID>) -> [CalendarEvent] {
        events.filter { ids.contains($0.id) }
    }

    /// Answers the given invitations, then reloads. Ones that can't be answered are skipped.
    func respond(_ response: MeetingResponse, to chosen: [CalendarEvent]) async {
        let targets = CalendarStore.responseTargets(chosen, wholeSeries: options.wholeSeries)
        guard !targets.isEmpty, progress == nil else { return }
        resultMessage = nil
        progress = (0, targets.count)
        let outcome = await store.respond(to: chosen, with: response, options: options) { [weak self] done in
            self?.progress = (done, targets.count)
        }
        progress = nil
        options.comment = ""
        var message = "\(response.status == "TentativelyAccepted" ? "Tentatively accepted" : response.status) \(outcome.succeeded) invitation\(outcome.succeeded == 1 ? "" : "s")."
        if !outcome.failures.isEmpty {
            let first = outcome.failures[0]
            message += " \(outcome.failures.count) failed, starting with “\(first.subject)”: \(first.reason)"
        }
        resultMessage = message
        await load()
    }
}
