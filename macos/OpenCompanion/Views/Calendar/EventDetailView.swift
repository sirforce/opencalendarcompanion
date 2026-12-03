import SwiftUI

/// Everything about one meeting: when and where, a Join button, your response, who's invited and the notes.
struct EventDetailView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("notifyOrganizerOnResponse") private var notifyOrganizer = true
    let event: CalendarEvent

    @State private var detail: EventDetail?
    @State private var loadError: String?
    @State private var responding: MeetingResponse?
    @State private var responseError: String?
    @State private var copied = false
    @State private var relatedMail: [MailMessage] = []

    private var joinURL: URL? { detail?.joinURL ?? event.joinURL }
    private var response: String { detail?.response ?? event.response }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                if !event.isCancelled, let detail, event.isOrganizer || (!detail.attendees.isEmpty && !event.isAllDay) {
                    HStack(spacing: 8) {
                        if !event.isAllDay {
                            Button(event.isOrganizer ? "Reschedule…" : "Propose New Time…", systemImage: "calendar.badge.clock") {
                                model.schedule(event, attendees: detail.attendees)
                            }
                            .help(event.isOrganizer ? "See when everyone is free and move this meeting"
                                  : "See when everyone is free and suggest another time to the organizer")
                        }
                        if event.isOrganizer {
                            if !event.isAllDay {
                                Button("Edit…", systemImage: "pencil") { model.edit(event) }
                                    .help("Change the title, people, place, notes or time")
                            }
                            Button("Cancel Meeting…", systemImage: "calendar.badge.minus", role: .destructive) { model.cancel(event) }
                                .help("Cancel this meeting and tell everyone invited")
                        }
                        Button("Forward…", systemImage: "arrowshape.turn.up.right") { model.forward(event) }
                            .help("Send this invitation to someone else")
                    }
                }
                if let url = joinURL, !event.isCancelled { joinSection(url) }
                if !event.isOrganizer, !event.isCancelled, detail?.responseRequested != false { responseSection }
                peopleSection
                notesSection
                relatedSection
                footer
            }
            .padding(24)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: event.id) { await load() }
    }

    private func load() async {
        loadError = nil
        do {
            detail = try await model.calendar.detail(for: event)
            // Getting ready for it: recent mail about the same subject.
            relatedMail = await model.mail.related(to: event.subject)
        } catch is CancellationError {
        } catch {
            loadError = error.localizedDescription
        }
    }

    // MARK: Sections

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 3)
                .fill(model.calendar.color(for: event))
                .frame(width: 6)
            VStack(alignment: .leading, spacing: 8) {
                Text(event.subject)
                    .font(.title2.weight(.bold))
                    .strikethrough(event.isCancelled)
                    .textSelection(.enabled)
                HStack(spacing: 6) {
                    if event.isCancelled { Badge("Cancelled", symbol: "xmark.circle", tint: .red) }
                    if event.isRecurring { Badge("Repeats", symbol: "repeat", tint: .secondary) }
                    if let category = event.category { Badge(category, symbol: "tag", tint: model.calendar.color(for: event)) }
                    if event.showAs != "Busy" { Badge(showAsTitle, symbol: "circle.lefthalf.filled", tint: .secondary) }
                }
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(dayText)
                        Text(timeText).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "clock")
                }
                if let location = event.location {
                    Label(location, systemImage: "mappin.and.ellipse")
                        .textSelection(.enabled)
                }
                if let clashes = model.calendar.conflicts[event.id] {
                    Label("Overlaps with \(clashes.joined(separator: ", "))", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func joinSection(_ url: URL) -> some View {
        let provider = MeetingLink.provider(for: url)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    Launcher.join(url)
                } label: {
                    Label(provider.joinTitle, systemImage: provider.symbol)
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)

                Button {
                    Launcher.copy(url.absoluteString)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        copied = false
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy Link", systemImage: copied ? "checkmark" : "link")
                }
                .controlSize(.large)

                Button("Open in Browser", systemImage: "safari") { Launcher.open(url) }
                    .labelStyle(.iconOnly)
                    .controlSize(.large)
                    .help("Open the meeting link in your browser")
            }
            if let detail, detail.conferenceID != nil || detail.tollNumber != nil {
                Text([detail.tollNumber.map { "Dial in: \($0)" }, detail.conferenceID.map { "Conference ID: \($0)" }]
                    .compactMap { $0 }.joined(separator: "  ·  "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private var responseSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Your Response")
            HStack(spacing: 8) {
                ForEach(MeetingResponse.allCases) { option in
                    let isCurrent = response == option.status
                    Button {
                        respond(option)
                    } label: {
                        Label(option.title, systemImage: isCurrent ? option.symbol + ".fill" : option.symbol)
                    }
                    .tint(isCurrent ? tint(for: option) : nil)
                    .buttonStyle(.bordered)
                    .disabled(responding != nil)
                }
                if responding != nil { ProgressView().controlSize(.small) }
            }
            Toggle("Send my response to the organizer", isOn: $notifyOrganizer)
                .toggleStyle(.checkbox)
                .font(.callout)
            if let responseError {
                Label(responseError, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.red)
            } else if response == "NotResponded" || response == "None" {
                Text("You haven't responded yet.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var peopleSection: some View {
        if let name = event.organizer ?? event.organizerEmail {
            VStack(alignment: .leading, spacing: 6) {
                SectionTitle("Organizer")
                AttendeeRow(person: Person(name: name, email: event.organizerEmail), status: nil)
            }
        }
        if let detail {
            let others = detail.attendees.filter { $0.email?.lowercased() != event.organizerEmail?.lowercased() || $0.email == nil }
            ForEach(["Required", "Optional", "Resource"], id: \.self) { type in
                let group = others.filter { $0.type == type }
                if !group.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionTitle("\(type == "Resource" ? "Rooms & Resources" : type) (\(group.count))")
                        ForEach(group) { attendee in
                            AttendeeRow(person: Person(name: attendee.name, email: attendee.email), status: attendee.response)
                        }
                    }
                }
            }
        } else if loadError == nil {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Loading details…").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var notesSection: some View {
        if let loadError {
            VStack(alignment: .leading, spacing: 6) {
                Label("Couldn't load the full details. \(loadError)", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                Button("Try Again") { Task { await load() } }
            }
            if let preview = event.preview { notes(preview) }
        } else if let body = detail?.body, !body.isEmpty {
            notes(body)
        }
    }

    @ViewBuilder private var relatedSection: some View {
        if !relatedMail.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                SectionTitle("Related Mail")
                ForEach(relatedMail.prefix(5)) { message in
                    Button {
                        model.readingMail = message
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: message.hasAttachments ? "paperclip" : "envelope").foregroundStyle(.secondary).frame(width: 16)
                            Text(message.sender).lineLimit(1).frame(width: 140, alignment: .leading)
                            Text(message.subject).foregroundStyle(.secondary).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(message.received.formatted(.dateTime.month(.abbreviated).day())).font(.caption).foregroundStyle(.secondary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func notes(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle("Notes")
            Text(Self.linkified(text))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
        }
    }

    private var footer: some View {
        HStack {
            if let link = event.webLink {
                Button("Open in Outlook", systemImage: "arrow.up.forward.app") { Launcher.open(link) }
            }
            if let email = event.organizerEmail, !event.isOrganizer {
                Button("Email Organizer", systemImage: "envelope") {
                    model.compose(toAddress: email, name: event.organizer ?? "", subject: event.subject)
                }
            }
            if let detail, !detail.attendees.isEmpty {
                Button("Email Everyone", systemImage: "envelope.badge.person.crop") { model.emailParticipants(of: event) }
                    .help("Write to the organizer and all attendees")
            }
        }
    }

    // MARK: Helpers

    private func respond(_ option: MeetingResponse) {
        responding = option
        responseError = nil
        Task {
            do {
                try await model.calendar.respond(to: event, with: option, notifyOrganizer: notifyOrganizer)
                detail?.response = option.status
            } catch {
                responseError = "Couldn't send your response. \(error.localizedDescription)"
            }
            responding = nil
        }
    }

    private func tint(for option: MeetingResponse) -> Color {
        switch option {
        case .accept: .green
        case .tentative: .orange
        case .decline: .red
        }
    }

    private var showAsTitle: String {
        switch event.showAs {
        case "Oof": "Out of office"
        case "WorkingElsewhere": "Working elsewhere"
        default: event.showAs
        }
    }

    private var dayText: String {
        let lastDay = event.isAllDay ? event.end.addingTimeInterval(-1) : event.end
        if event.start.isSameDay(as: lastDay) {
            return event.start.formatted(.dateTime.weekday(.wide).month(.wide).day().year())
        }
        return (event.start..<lastDay).formatted(.interval.weekday(.abbreviated).month(.abbreviated).day())
    }

    private var timeText: String {
        if event.isAllDay { return "All day" }
        return "\(Formats.timeRange(event)) · \(Formats.duration(event.end.timeIntervalSince(event.start)))"
    }

    /// Turns web and mail addresses in plain text into links.
    static func linkified(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return result }
        for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let url = match.url, ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? ""),
                  let range = Range(match.range, in: text),
                  let attributed = Range(range, in: result) else { continue }
            result[attributed].link = url
        }
        return result
    }
}

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
    }
}

private struct Badge: View {
    let text: String
    let symbol: String
    let tint: Color

    init(_ text: String, symbol: String, tint: Color) {
        self.text = text
        self.symbol = symbol
        self.tint = tint
    }

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .foregroundStyle(tint)
            .background(tint.opacity(0.14), in: .capsule)
    }
}

/// An invitee with their photo and how they answered. Clicking opens their people card.
private struct AttendeeRow: View {
    @Environment(AppModel.self) private var model
    let person: Person
    /// Nil for the organizer, who has nothing to answer.
    let status: String?

    var body: some View {
        Button {
            model.show(person)
        } label: {
            HStack(spacing: 10) {
                AvatarView(person: person, size: 30)
                VStack(alignment: .leading, spacing: 0) {
                    Text(person.name).lineLimit(1)
                    if let email = person.email, email.caseInsensitiveCompare(person.name) != .orderedSame {
                        Text(email).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if let status { statusLabel(status) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(person.email == nil)
        .contextMenu { PersonMenu(model: model, person: person) }
    }

    @ViewBuilder private func statusLabel(_ status: String) -> some View {
        switch status {
        case "Accepted", "Organizer":
            Label("Accepted", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case "TentativelyAccepted":
            Label("Tentative", systemImage: "questionmark.circle.fill").foregroundStyle(.orange)
        case "Declined":
            Label("Declined", systemImage: "xmark.circle.fill").foregroundStyle(.red)
        default:
            Label("No response", systemImage: "circle.dashed").foregroundStyle(.tertiary)
        }
    }
}
