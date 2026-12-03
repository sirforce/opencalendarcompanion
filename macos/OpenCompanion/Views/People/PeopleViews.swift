import SwiftUI

/// A round photo, or coloured initials when there's no photo.
struct AvatarView: View {
    @Environment(AppModel.self) private var model
    let person: Person
    var size: CGFloat = 36

    @State private var photo: NSImage?

    var body: some View {
        ZStack {
            Circle().fill(Palette.avatarColor(for: person.email ?? person.name))
            Text(person.initials)
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(.white)
            if let photo {
                Image(nsImage: photo)
                    .resizable()
                    .scaledToFill()
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .overlay(alignment: .bottomTrailing) {
            // Their Teams status, for people we know the directory id of.
            if let presence = model.people.presence(of: person) {
                let dot = max(9, size * 0.3)
                Image(systemName: presence.availability.symbol)
                    .resizable()
                    .frame(width: dot, height: dot)
                    .foregroundStyle(presence.availability.color)
                    .background(Circle().fill(.background).padding(-1.5))
                    .offset(x: 1, y: 1)
                    .help(presence.title)
            }
        }
        .accessibilityHidden(true)
        .task(id: "\(person.email ?? "")#\(model.people.revision)") {
            model.people.needPresence(of: person)
            photo = await model.people.photo(for: person.email)
        }
    }
}

struct PersonMenu: View {
    let model: AppModel
    let person: Person

    var body: some View {
        Button("Open", systemImage: "person.crop.circle") { model.show(person) }
        if let email = person.email {
            Button("Chat in Teams", systemImage: "bubble.left") { Launcher.chat(with: email) }
            Button("Call in Teams", systemImage: "phone") { Launcher.call(email) }
            Button("Send Email", systemImage: "envelope") { model.compose(toAddress: email, name: person.name) }
            Button("Schedule a Meeting", systemImage: "calendar.badge.plus") { model.newMeeting(withAddress: email, name: person.name) }
            Divider()
            Button("Copy Email", systemImage: "doc.on.doc") { Launcher.copy(email) }
            Button(model.people.isFavorite(person) ? "Remove from Favorites" : "Add to Favorites",
                   systemImage: model.people.isFavorite(person) ? "star.slash" : "star") {
                model.people.toggleFavorite(person)
            }
        }
    }
}

struct PersonRow: View {
    @Environment(AppModel.self) private var model
    let person: Person
    var avatarSize: CGFloat = 36
    /// True when this row is the person whose card is open.
    var isCurrent = false
    /// When set, a click starts a fresh trail instead of adding to the current one.
    var startsNewPath = false

    var body: some View {
        Button {
            model.show(person, replacingPath: startsNewPath)
        } label: {
            HStack(spacing: 10) {
                AvatarView(person: person, size: avatarSize)
                VStack(alignment: .leading, spacing: 1) {
                    Text(person.name)
                        .fontWeight(isCurrent ? .semibold : .regular)
                        .lineLimit(1)
                    if !person.subtitle.isEmpty {
                        Text(person.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 8)
            .background(isCurrent ? AnyShapeStyle(.selection) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(person.email ?? person.name)
        .contextMenu { PersonMenu(model: model, person: person) }
    }
}

/// The middle column in people mode.
struct PeopleColumn: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let store = model.people
        let query = store.query.trimmingCharacters(in: .whitespaces)
        Group {
            if !query.isEmpty {
                PeopleList(key: "search:\(query)", emptyTitle: "No People Found", emptySymbol: "magnifyingglass") {
                    // Wait for a pause in typing before searching.
                    try await Task.sleep(for: .milliseconds(250))
                    return try await store.search(query)
                }
            } else {
                switch model.section {
                case .favorites:
                    if store.favorites.isEmpty {
                        ContentUnavailableView("No Favorites Yet", systemImage: "star",
                                               description: Text("Open someone's card and click the star."))
                    } else {
                        PeopleScroll(people: store.favorites)
                    }
                case .recent:
                    PeopleList(key: "recent", emptyTitle: "Nobody from Your Recent Meetings", emptySymbol: "clock") {
                        try await store.recent()
                    }
                case .org:
                    MyOrgColumn()
                default:
                    PeopleList(key: "top", emptyTitle: "No People Yet", emptySymbol: "person.2") {
                        try await store.top()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct PeopleScroll: View {
    @Environment(AppModel.self) private var model
    let people: [Person]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                ForEach(people) { person in
                    PersonRow(person: person, isCurrent: model.personPath.last?.id == person.id, startsNewPath: true)
                }
            }
            .padding(8)
        }
    }
}

/// Loads a list of people and shows it, a spinner, an empty state or an error.
private struct PeopleList: View {
    @Environment(AppModel.self) private var model
    let key: String
    let emptyTitle: String
    let emptySymbol: String
    let load: () async throws -> [Person]

    @State private var people: [Person]?
    @State private var error: String?
    @State private var attempt = 0

    var body: some View {
        Group {
            if let error {
                LoadFailureView(title: "Couldn't Load People", message: error) { attempt += 1 }
            } else if let people {
                if people.isEmpty {
                    ContentUnavailableView(emptyTitle, systemImage: emptySymbol)
                } else {
                    PeopleScroll(people: people)
                }
            } else {
                ProgressView()
            }
        }
        .task(id: "\(key)#\(model.people.revision)#\(attempt)") {
            error = nil
            do {
                let loaded = try await load()
                people = loaded
            } catch is CancellationError {
            } catch {
                people = nil
                self.error = error.localizedDescription
            }
        }
    }
}

private struct MyOrgColumn: View {
    @Environment(AppModel.self) private var model
    @State private var org: OrgView?
    @State private var error: String?
    @State private var attempt = 0

    var body: some View {
        Group {
            if let error {
                LoadFailureView(title: "Couldn't Load Your Org", message: error) { attempt += 1 }
            } else if let org {
                ScrollView {
                    OrgSections(org: org, startsNewPath: true)
                        .padding(8)
                }
            } else {
                ProgressView()
            }
        }
        .task(id: "\(model.people.revision)#\(attempt)") {
            error = nil
            do {
                org = try await model.people.me()
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// The reporting chain down to a person, then their direct reports and peers.
struct OrgSections: View {
    @Environment(AppModel.self) private var model
    let org: OrgView
    var startsNewPath = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 1) {
                if !org.managers.isEmpty { SectionTitle("Reports To").padding(.leading, 8).padding(.bottom, 4) }
                ForEach(Array(org.managers.enumerated()), id: \.element.id) { depth, manager in
                    chainRow(manager, depth: depth, isCurrent: false)
                }
                chainRow(org.person, depth: org.managers.count, isCurrent: true)
            }
            if !org.reports.isEmpty {
                CollapsiblePeople(title: "Direct Reports", people: org.reports, limit: 10, startsNewPath: startsNewPath)
            }
            if !org.peers.isEmpty {
                CollapsiblePeople(title: "Works With", people: org.peers, limit: 6, startsNewPath: startsNewPath)
            }
        }
    }

    private func chainRow(_ person: Person, depth: Int, isCurrent: Bool) -> some View {
        HStack(spacing: 0) {
            if depth > 0 {
                Image(systemName: "arrow.turn.down.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .frame(width: 18)
                    .padding(.leading, CGFloat(min(depth - 1, 8)) * 14 + 6)
            }
            PersonRow(person: person, avatarSize: isCurrent ? 36 : 28,
                      isCurrent: isCurrent && model.personPath.last?.id == person.id, startsNewPath: startsNewPath)
        }
    }
}

/// Shows a few people and a "Show all" button for long lists, such as big teams.
private struct CollapsiblePeople: View {
    let title: String
    let people: [Person]
    let limit: Int
    let startsNewPath: Bool

    @State private var expanded = false

    var body: some View {
        let showAll = expanded || people.count <= limit + 2
        VStack(alignment: .leading, spacing: 1) {
            SectionTitle("\(title) (\(people.count))").padding(.leading, 8).padding(.bottom, 4)
            ForEach(showAll ? people : Array(people.prefix(limit))) { person in
                PersonRow(person: person, startsNewPath: startsNewPath)
            }
            if !showAll {
                Button("Show All \(people.count)") { expanded = true }
                    .buttonStyle(.link)
                    .padding(.leading, 8)
                    .padding(.top, 4)
            }
        }
    }
}
