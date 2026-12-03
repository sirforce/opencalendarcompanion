import AppKit
import Observation

@Observable
final class PeopleStore {
    private(set) var favorites: [Person] = []
    /// Bumped whenever cached people are thrown away, so views know to load again.
    private(set) var revision = 0
    var query = ""

    @ObservationIgnored private let source: any PeopleSource
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var lists: [String: Task<[Person], Error>] = [:]
    @ObservationIgnored private var orgs: [String: Task<OrgView, Error>] = [:]
    @ObservationIgnored private var photos: [String: Task<NSImage?, Never>] = [:]
    @ObservationIgnored private var photoSlots = 4
    @ObservationIgnored private var photoQueue: [CheckedContinuation<Void, Never>] = []

    private static let favoritesKey = "favoritePeople"

    init(source: any PeopleSource, defaults: UserDefaults = .standard) {
        self.source = source
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.favoritesKey), let saved = try? JSONDecoder().decode([Person].self, from: data) {
            favorites = saved
        }
    }

    func reset() {
        lists.removeAll()
        orgs.removeAll()
        photos.removeAll()
        presenceAsked.removeAll()
        source.reset()
        revision += 1
    }

    // MARK: Lists

    /// The people you work with most.
    func top() async throws -> [Person] {
        try await list("top") { [source] in try await source.search("", size: 30) }
    }

    func search(_ text: String) async throws -> [Person] {
        try await list("search:" + text.lowercased()) { [source] in try await source.search(text, size: 25) }
    }

    func recent() async throws -> [Person] {
        try await list("recent") { [self, source] in
            let me = try await self.me()
            return try await source.recent(excluding: me.person.email ?? "")
        }
    }

    private func list(_ key: String, _ load: @escaping () async throws -> [Person]) async throws -> [Person] {
        if let known = lists[key] { return try await known.value }
        let task = Task { try await load() }
        lists[key] = task
        do { return try await task.value } catch {
            lists[key] = nil
            throw error
        }
    }

    // MARK: Org chart

    func me() async throws -> OrgView { try await org(key: "me") }

    func org(for person: Person) async throws -> OrgView {
        guard let key = person.key else { throw PersonNotFound() }
        return try await org(key: key)
    }

    private func org(key: String) async throws -> OrgView {
        let cacheKey = key.lowercased()
        if let known = orgs[cacheKey] { return try await known.value }
        let task = Task { [source] in try await source.org(for: key) }
        orgs[cacheKey] = task
        do { return try await task.value } catch {
            orgs[cacheKey] = nil
            throw error
        }
    }

    // MARK: Presence

    /// Teams status by directory id, refreshed about once a minute.
    private(set) var presences: [String: Presence] = [:]
    /// False once the service has refused, so the app stops asking.
    private(set) var presenceAvailable = true
    @ObservationIgnored private var presenceAsked: [String: Date] = [:]
    @ObservationIgnored private var presenceQueue: Set<String> = []
    @ObservationIgnored private var presenceFlush: Task<Void, Never>?

    func presence(of person: Person) -> Presence? {
        person.directoryID.flatMap { presences[$0.lowercased()] }
    }

    /// Asks for someone's status soon. Requests made close together go out as one.
    func needPresence(of person: Person) {
        guard presenceAvailable, let id = person.directoryID?.lowercased(), !id.isEmpty else { return }
        if let asked = presenceAsked[id], Date().timeIntervalSince(asked) < 60 { return }
        presenceAsked[id] = Date()
        presenceQueue.insert(id)
        guard presenceFlush == nil else { return }
        presenceFlush = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            await self?.flushPresence()
        }
    }

    private func flushPresence() async {
        let ids = Array(presenceQueue.prefix(100))
        presenceQueue.subtract(ids)
        presenceFlush = nil
        do {
            let found = try await source.presence(for: ids)
            presences.merge(found) { _, new in new }
        } catch let error as HTTPError where error.status == 401 || error.status == 403 {
            presenceAvailable = false
        } catch {
            // A passing failure: they can be asked for again.
            ids.forEach { presenceAsked[$0] = nil }
        }
        if !presenceQueue.isEmpty { presenceFlush = Task { [weak self] in await self?.flushPresence() } }
    }

    // MARK: Photos

    func photo(for email: String?) async -> NSImage? {
        guard let email, !email.isEmpty else { return nil }
        let key = email.lowercased()
        if let known = photos[key] { return await known.value }
        let task = Task { [weak self, source] () -> NSImage? in
            // At most four photo downloads at a time, so a long list doesn't flood the service.
            await self?.acquirePhotoSlot()
            let data = await source.photo(for: email)
            self?.releasePhotoSlot()
            return data.flatMap { NSImage(data: $0) }
        }
        photos[key] = task
        return await task.value
    }

    private func acquirePhotoSlot() async {
        if photoSlots > 0 {
            photoSlots -= 1
            return
        }
        await withCheckedContinuation { photoQueue.append($0) }
    }

    private func releasePhotoSlot() {
        if photoQueue.isEmpty {
            photoSlots += 1
        } else {
            photoQueue.removeFirst().resume()
        }
    }

    // MARK: Favorites (kept on this Mac)

    func isFavorite(_ person: Person) -> Bool {
        guard let email = person.email?.lowercased() else { return false }
        return favorites.contains { $0.email?.lowercased() == email }
    }

    func toggleFavorite(_ person: Person) {
        guard let email = person.email?.lowercased() else { return }
        if isFavorite(person) {
            favorites.removeAll { $0.email?.lowercased() == email }
        } else {
            favorites.append(person)
            favorites.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        if let data = try? JSONEncoder().encode(favorites) { defaults.set(data, forKey: Self.favoritesKey) }
    }
}
