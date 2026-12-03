import Foundation
import Observation

/// Sends messages and remembers who you write to, so they can be picked again quickly.
/// What it remembers stays on this Mac.
@Observable
final class MailStore {
    struct Remembered: Codable, Hashable {
        var recipient: Recipient
        var uses: Int
        var lastUsed: Date
    }

    private struct Saved: Codable {
        var recents: [Remembered] = []
        var lists: [RecipientList] = []
        var last: RecipientSet?
    }

    static let rememberKey = "rememberRecipients"
    static let signatureKey = "mailSignature"
    private static let storageKey = "mailRecipientMemory"
    private static let maxRecents = 200

    /// People you've written to, most recent first.
    private(set) var recents: [Remembered] = []
    private(set) var lists: [RecipientList] = []
    /// Everyone on the last message you sent.
    private(set) var lastRecipients: RecipientSet?

    @ObservationIgnored private let source: any MailSource
    @ObservationIgnored private let people: PeopleStore?
    @ObservationIgnored private let defaults: UserDefaults

    /// `discardingSampleData` drops anything saved for the demo's fictional people, which an
    /// earlier build could leave in the real store. Their addresses are at example.com, a
    /// domain reserved for examples that no real mailbox can use.
    init(source: any MailSource, people: PeopleStore?, defaults: UserDefaults = .standard, discardingSampleData: Bool = false) {
        self.source = source
        self.people = people
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey), let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            recents = saved.recents
            lists = saved.lists
            lastRecipients = saved.last
        }
        if discardingSampleData { discardSampleData() }
    }

    private func discardSampleData() {
        func isSample(_ recipient: Recipient) -> Bool { recipient.email.lowercased().hasSuffix("@example.com") }
        func cleaned(_ set: RecipientSet) -> RecipientSet {
            RecipientSet(to: set.to.filter { !isSample($0) }, cc: set.cc.filter { !isSample($0) }, bcc: set.bcc.filter { !isSample($0) })
        }
        let before = (recents, lists, lastRecipients)
        recents.removeAll { isSample($0.recipient) }
        lists = lists.map { RecipientList(id: $0.id, name: $0.name, recipients: cleaned($0.recipients)) }.filter { !$0.recipients.isEmpty }
        lastRecipients = lastRecipients.map(cleaned).flatMap { $0.isEmpty ? nil : $0 }
        if before.0 != recents || before.1 != lists || before.2 != lastRecipients { persist() }
    }

    var remembersRecipients: Bool { defaults.object(forKey: Self.rememberKey) as? Bool ?? true }

    // MARK: Sending

    func send(_ message: OutgoingMessage) async throws {
        try await source.send(message)
        if remembersRecipients { remember(message.recipients) }
    }

    func saveDraft(_ message: OutgoingMessage) async throws {
        try await source.saveDraft(message)
    }

    // MARK: Reading

    /// The messages in the list: the inbox, or search results.
    private(set) var messages: [MailMessage] = []
    private(set) var hasLoadedMessages = false
    private(set) var isLoadingMessages = false
    private(set) var messagesError: String?
    var selectedMessageID: String?
    var query = "" {
        didSet { if query != oldValue { Task { await loadMessages(debounced: true) } } }
    }
    @ObservationIgnored private var messageGeneration = 0
    @ObservationIgnored private var bodies: [String: MailBody] = [:]

    var unreadCount: Int { messages.count { !$0.isRead } }
    var invitations: [MailMessage] { messages.filter(\.isMeetingMessage) }
    var selectedMessage: MailMessage? { messages.first { $0.id == selectedMessageID } }

    func loadMessages(debounced: Bool = false) async {
        messageGeneration += 1
        let mine = messageGeneration
        if debounced {
            try? await Task.sleep(for: .milliseconds(350))
            guard mine == messageGeneration else { return }
        }
        isLoadingMessages = true
        defer { if mine == messageGeneration { isLoadingMessages = false } }
        do {
            let loaded = try await source.messages(search: query, limit: 60)
            guard mine == messageGeneration else { return }
            messages = loaded
            hasLoadedMessages = true
            messagesError = nil
        } catch {
            guard mine == messageGeneration else { return }
            messagesError = error.localizedDescription
        }
    }

    func body(of message: MailMessage) async throws -> MailBody {
        if let known = bodies[message.id] { return known }
        let body = try await source.body(of: message)
        bodies[message.id] = body
        return body
    }

    func setRead(_ isRead: Bool, _ message: MailMessage) async {
        guard message.isRead != isRead else { return }
        if let index = messages.firstIndex(where: { $0.id == message.id }) { messages[index].isRead = isRead }
        if (try? await source.setRead(isRead, message: message)) == nil,
           let index = messages.firstIndex(where: { $0.id == message.id }) {
            messages[index].isRead = !isRead
        }
    }

    func reply(to message: MailMessage, html: String, all: Bool) async throws {
        try await source.reply(to: message, html: html, all: all)
    }

    func forward(_ message: MailMessage, to recipients: [Recipient], comment: String) async throws {
        try await source.forward(message, to: recipients, comment: comment)
        if remembersRecipients { remember(RecipientSet(to: recipients)) }
    }

    /// Moves a message to Deleted Items. Returns the id to give `restore` to undo it.
    @discardableResult func delete(_ message: MailMessage) async throws -> String? {
        let deletedID = try await source.delete(message)
        messages.removeAll { $0.id == message.id }
        if selectedMessageID == message.id { selectedMessageID = nil }
        return deletedID
    }

    func restore(deletedID: String) async throws {
        try await source.restore(deletedID: deletedID)
        await loadMessages()
    }

    func eventID(for message: MailMessage) async -> String? { try? await source.eventID(for: message) }

    /// Recent mail mentioning a meeting's subject, for preparing for it.
    func related(to subject: String) async -> [MailMessage] {
        (try? await source.messages(search: subject, limit: 6)) ?? []
    }

    func resetMessages() {
        messageGeneration += 1
        messages = []
        bodies = [:]
        hasLoadedMessages = false
        selectedMessageID = nil
    }

    // MARK: Remembering

    func remember(_ set: RecipientSet, at date: Date = Date()) {
        guard !set.isEmpty else { return }
        for recipient in set.all {
            if let index = recents.firstIndex(where: { $0.recipient.id == recipient.id }) {
                recents[index].uses += 1
                recents[index].lastUsed = date
                if !recipient.name.isEmpty { recents[index].recipient = recipient }
            } else {
                recents.append(Remembered(recipient: recipient, uses: 1, lastUsed: date))
            }
        }
        recents.sort { $0.lastUsed != $1.lastUsed ? $0.lastUsed > $1.lastUsed : $0.uses > $1.uses }
        if recents.count > Self.maxRecents { recents.removeLast(recents.count - Self.maxRecents) }
        lastRecipients = set
        persist()
    }

    /// Saves a named list, replacing any list with the same name.
    func saveList(named name: String, recipients: RecipientSet) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !recipients.isEmpty else { return }
        if let index = lists.firstIndex(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            lists[index].recipients = recipients
        } else {
            lists.append(RecipientList(name: trimmed, recipients: recipients))
            lists.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        persist()
    }

    func deleteList(_ list: RecipientList) {
        lists.removeAll { $0.id == list.id }
        persist()
    }

    /// Forgets remembered recipients; saved lists are kept unless `includingLists`.
    func forget(includingLists: Bool = false) {
        recents = []
        lastRecipients = nil
        if includingLists { lists = [] }
        persist()
    }

    private func persist() {
        let saved = Saved(recents: recents, lists: lists, last: lastRecipients)
        if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: Self.storageKey) }
    }

    // MARK: Suggestions

    /// Remembered recipients matching `query`, best first. An empty query gives the most recent.
    func remembered(matching query: String, excluding taken: Set<String>, limit: Int = 8) -> [Recipient] {
        let text = query.trimmingCharacters(in: .whitespaces)
        return recents
            .filter { !taken.contains($0.recipient.id) }
            .filter { text.isEmpty || $0.recipient.name.localizedCaseInsensitiveContains(text) || $0.recipient.email.localizedCaseInsensitiveContains(text) }
            .prefix(limit)
            .map(\.recipient)
    }

    /// Someone offered by the people picker.
    struct Suggestion: Identifiable, Hashable {
        var recipient: Recipient
        /// Job title and department, when the directory gave them.
        var detail = ""
        /// True for someone you've written to before.
        var isRemembered = false
        var id: String { recipient.id }
    }

    /// How well a person matches what was typed: 0 when a word of their name or their address
    /// starts with it, 1 when it appears somewhere, 2 otherwise (the directory matched on something else).
    static func matchRank(name: String, email: String, query: String) -> Int {
        let text = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !text.isEmpty else { return 0 }
        let words = name.lowercased().split { !$0.isLetter && !$0.isNumber }
        if words.contains(where: { $0.hasPrefix(text) }) || email.lowercased().hasPrefix(text) || name.lowercased().hasPrefix(text) { return 0 }
        if name.lowercased().contains(text) || email.lowercased().contains(text) { return 1 }
        return 2
    }

    func rememberedSuggestions(matching query: String, excluding taken: Set<String>, limit: Int) -> [Suggestion] {
        remembered(matching: query, excluding: taken, limit: limit).map { Suggestion(recipient: $0, isRemembered: true) }
    }

    /// People to offer while typing: those you've written to first, then the directory with
    /// the closest name matches ahead of looser ones.
    func suggestions(for query: String, excluding taken: Set<String>, limit: Int = 7) async -> [Suggestion] {
        let text = query.trimmingCharacters(in: .whitespaces)
        var results = rememberedSuggestions(matching: text, excluding: taken, limit: text.isEmpty ? 5 : 3)
        guard text.count >= 2, let people else { return results }
        let found = (try? await people.search(text)) ?? []
        var seen = taken.union(results.map(\.id))
        let ranked = found.enumerated()
            .compactMap { index, person -> (rank: Int, order: Int, suggestion: Suggestion)? in
                guard let recipient = Recipient(person) else { return nil }
                let detail = [person.title, person.department].compactMap { $0 }.joined(separator: " · ")
                return (Self.matchRank(name: person.name, email: recipient.email, query: text), index, Suggestion(recipient: recipient, detail: detail))
            }
            .sorted { $0.rank != $1.rank ? $0.rank < $1.rank : $0.order < $1.order }
        // Fill in titles for remembered people the directory also returned.
        for index in results.indices {
            if let match = ranked.first(where: { $0.suggestion.id == results[index].id }) { results[index].detail = match.suggestion.detail }
        }
        for entry in ranked where results.count < limit && seen.insert(entry.suggestion.id).inserted {
            results.append(entry.suggestion)
        }
        return results
    }
}
