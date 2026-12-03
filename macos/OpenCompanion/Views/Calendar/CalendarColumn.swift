import SwiftUI

/// The middle column in calendar mode: the week strip above a day timeline, agenda or search results.
struct CalendarColumn: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let store = model.calendar
        VStack(spacing: 0) {
            WeekStrip()
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            Divider()
            if !store.hasLoaded {
                if let error = store.error {
                    LoadFailureView(title: "Couldn't Load Your Calendar", message: error) {
                        Task { await store.ensure(force: true) }
                    }
                } else {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text(model.auth?.state == .signInVisible ? "Finish signing in to Microsoft 365…" : "Signing in to Microsoft 365…")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if !store.query.trimmingCharacters(in: .whitespaces).isEmpty {
                SearchResultsView()
            } else if model.section == .agenda {
                AgendaView()
            } else {
                DayTimelineView(day: store.selectedDay)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if store.hasLoaded, let error = store.error {
                HStack {
                    Label(error, systemImage: "exclamationmark.triangle").lineLimit(2)
                    Spacer()
                    Button("Try Again") { Task { await store.ensure(force: true) } }
                }
                .font(.callout)
                .padding(10)
                .background(.bar)
            }
        }
    }
}

/// Seven day buttons for the selected week, with a dot under days that have events.
struct WeekStrip: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let store = model.calendar
        let start = store.selectedDay.startOfWeek
        let today = store.now.startOfDay
        HStack(spacing: 2) {
            Button("Previous Week", systemImage: "chevron.left") { store.selectedDay = store.selectedDay.adding(days: -7) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
            ForEach(0..<7, id: \.self) { offset in
                let day = start.adding(days: offset)
                let isSelected = day.isSameDay(as: store.selectedDay)
                let isToday = day.isSameDay(as: today)
                Button {
                    store.selectedDay = day
                } label: {
                    VStack(spacing: 3) {
                        Text(day.formatted(.dateTime.weekday(.narrow)))
                            .font(.caption2)
                            .foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary))
                        Text(day.formatted(.dateTime.day()))
                            .font(.body.weight(isToday || isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? AnyShapeStyle(.white) : isToday ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
                        Circle()
                            .fill(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(Color.accentColor))
                            .frame(width: 4, height: 4)
                            .opacity(store.isBusy(day) ? 1 : 0)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 9))
                    .contentShape(.rect(cornerRadius: 9))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            Button("Next Week", systemImage: "chevron.right") { store.selectedDay = store.selectedDay.adding(days: 7) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
        }
    }
}

/// A compact month grid for jumping to any date.
struct MonthPicker: View {
    @Environment(AppModel.self) private var model
    @Binding var selection: Date
    @State private var month = Date().startOfDay

    private var calendar: Calendar { .current }

    var body: some View {
        let first = calendar.dateInterval(of: .month, for: month)?.start ?? month
        let gridStart = first.startOfWeek
        let today = Date().startOfDay
        VStack(spacing: 6) {
            HStack {
                Text(first.formatted(.dateTime.month(.wide).year()))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("Previous Month", systemImage: "chevron.left") { shift(-1) }
                Button("Next Month", systemImage: "chevron.right") { shift(1) }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
                // Negative ids keep the heading cells distinct from the day cells below.
                ForEach(-7..<0, id: \.self) { i in
                    Text(gridStart.adding(days: i + 7).formatted(.dateTime.weekday(.narrow)))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                ForEach(0..<42, id: \.self) { i in
                    let day = gridStart.adding(days: i)
                    let inMonth = calendar.isDate(day, equalTo: first, toGranularity: .month)
                    let isSelected = day.isSameDay(as: selection)
                    let isToday = day.isSameDay(as: today)
                    // Days with something scheduled are bold with a dot; empty days are lighter.
                    let isBusy = model.calendar.busyDays.contains(day)
                    Button {
                        selection = day
                    } label: {
                        Text(day.formatted(.dateTime.day()))
                            .font(.caption.weight(isBusy || isToday ? .bold : .regular))
                            .monospacedDigit()
                            .foregroundStyle(isSelected ? AnyShapeStyle(.white) : isToday ? AnyShapeStyle(Color.accentColor)
                                             : !inMonth ? AnyShapeStyle(.tertiary) : isBusy ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                            .frame(maxWidth: .infinity, minHeight: 22)
                            .background(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.clear), in: .circle)
                            .overlay(alignment: .bottom) {
                                if isBusy, !isSelected {
                                    Circle()
                                        .fill(inMonth ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                                        .frame(width: 3.5, height: 3.5)
                                        .offset(y: 1.5)
                                }
                            }
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(day.formatted(date: .complete, time: .omitted) + (isBusy ? ", has events" : ""))
                }
            }
        }
        .task(id: "\(first.timeIntervalSince1970)#\(model.calendar.revision)#\(model.calendar.hasLoaded)") {
            await model.calendar.loadBusyDays(forMonthContaining: first)
        }
        .onChange(of: selection, initial: true) { _, day in
            if !calendar.isDate(day, equalTo: month, toGranularity: .month) { month = day }
        }
    }

    private func shift(_ months: Int) {
        month = calendar.date(byAdding: .month, value: months, to: month) ?? month
    }
}

// MARK: - Shared event pieces

struct JoinButton: View {
    let event: CalendarEvent
    var iconOnly = false

    var body: some View {
        Button {
            Launcher.join(event.joinURL)
        } label: {
            Label("Join", systemImage: "video.fill")
                .labelStyle(JoinLabelStyle(iconOnly: iconOnly))
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .help(event.joinURL.map { MeetingLink.provider(for: $0).joinTitle } ?? "Join")
        .accessibilityLabel("Join \(event.subject)")
    }
}

private struct JoinLabelStyle: LabelStyle {
    let iconOnly: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            if !iconOnly { configuration.title }
        }
        .font(.caption.weight(.semibold))
    }
}

/// The right-click menu for an event anywhere it appears. The model is passed in because
/// menus are built apart from the views they belong to.
struct EventMenu: View {
    let model: AppModel
    let event: CalendarEvent

    var body: some View {
        if let url = event.joinURL, !event.isCancelled {
            Button("Join", systemImage: "video") { Launcher.join(url) }
            Button("Copy Meeting Link", systemImage: "link") { Launcher.copy(url.absoluteString) }
            Divider()
        }
        Button("Show Details", systemImage: "info.circle") {
            model.showMainWindow()
            model.show(event)
        }
        if event.canRespond {
            Menu("Respond", systemImage: "arrowshape.turn.up.left") {
                ForEach(MeetingResponse.allCases) { option in
                    Button(event.response == option.status ? "\(option.title) (Current)" : option.title, systemImage: option.symbol) {
                        model.respond(option, to: [event])
                    }
                }
            }
        }
        if !event.isCancelled, !event.isAllDay {
            Button(event.isOrganizer ? "Reschedule…" : "Propose New Time…", systemImage: "calendar.badge.clock") {
                model.schedule(event)
            }
        }
        if event.isOrganizer, !event.isCancelled {
            if !event.isAllDay {
                Button("Edit…", systemImage: "pencil") { model.edit(event) }
            }
            Button("Cancel Meeting…", systemImage: "calendar.badge.minus", role: .destructive) { model.cancel(event) }
        }
        if !event.isCancelled {
            Button("Forward…", systemImage: "arrowshape.turn.up.right") { model.forward(event) }
            Button("Running Late…", systemImage: "figure.run") { model.runningLate(for: event) }
        }
        Divider()
        Button("New Meeting with Participants", systemImage: "calendar.badge.plus") { model.newMeetingWithParticipants(of: event) }
        Button("Email Participants", systemImage: "envelope.badge.person.crop") { model.emailParticipants(of: event) }
        if let email = event.organizerEmail, !event.isOrganizer {
            Button("Email Organizer", systemImage: "envelope") { model.compose(toAddress: email, name: event.organizer ?? "", subject: event.subject) }
        }
        Button("Chat with Participants in Teams", systemImage: "bubble.left.and.bubble.right") { model.chatWithParticipants(of: event) }
        if let email = event.organizerEmail, !event.isOrganizer {
            Button("Show Organizer", systemImage: "person.crop.circle") {
                model.showMainWindow()
                model.show(Person(name: event.organizer ?? email, email: email))
            }
        }
        Divider()
        Button("Copy Details", systemImage: "doc.on.doc") { Launcher.copy(AppModel.summary(of: event)) }
        if let link = event.webLink {
            Button("Open in Outlook", systemImage: "arrow.up.forward.app") { Launcher.open(link) }
        }
    }
}

/// Marks a meeting that overlaps another one on your calendar.
struct ConflictFlag: View {
    let subjects: [String]

    var body: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .font(.caption2)
            .foregroundStyle(.orange)
            .help("Overlaps with " + subjects.joined(separator: ", "))
            .accessibilityLabel("Overlaps with " + subjects.joined(separator: ", "))
    }
}

/// One event in a list: time, colour bar, title, where and who, and a Join button.
struct EventRow: View {
    @Environment(AppModel.self) private var model
    let event: CalendarEvent
    var isSelected = false

    var body: some View {
        let past = event.end < model.calendar.now
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(event.isAllDay ? "All day" : event.start.shortTime)
                    .font(.callout.weight(.medium))
                if !event.isAllDay {
                    Text(event.end.shortTime)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .monospacedDigit()
            .frame(width: 66, alignment: .trailing)

            RoundedRectangle(cornerRadius: 2)
                .fill(model.calendar.color(for: event))
                .frame(width: 4)
                .opacity(event.isTentative ? 0.45 : 1)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(event.subject)
                        .font(.callout.weight(.semibold))
                        .strikethrough(event.isCancelled || event.isDeclined)
                        .lineLimit(2)
                    if event.isRecurring {
                        Image(systemName: "repeat").font(.caption2).foregroundStyle(.secondary)
                    }
                    if let clashes = model.calendar.conflicts[event.id] {
                        ConflictFlag(subjects: clashes)
                    }
                }
                if !event.subtitleParts.isEmpty {
                    Text(event.subtitleParts.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if event.joinURL != nil, !event.isCancelled {
                JoinButton(event: event)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .opacity(past || event.isCancelled || event.isDeclined ? 0.55 : 1)
        .background(isSelected ? AnyShapeStyle(.selection) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .onTapGesture { model.show(event) }
        .contextMenu { EventMenu(model: model, event: event) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// Events grouped under day headings.
struct EventGroupList: View {
    @Environment(AppModel.self) private var model
    let groups: [(day: Date, events: [CalendarEvent])]
    let emptyTitle: String

    var body: some View {
        let visible = groups.filter { !$0.events.isEmpty }
        if visible.isEmpty {
            ContentUnavailableView(emptyTitle, systemImage: "calendar.badge.checkmark")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2, pinnedViews: [.sectionHeaders]) {
                    ForEach(visible, id: \.day) { group in
                        Section {
                            ForEach(group.events) { event in
                                EventRow(event: event, isSelected: model.selectedEvent?.id == event.id)
                            }
                        } header: {
                            let isToday = group.day.isSameDay(as: model.calendar.now)
                            Text((isToday ? "Today · " : "") + group.day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(isToday ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(.bar)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
            }
        }
    }
}

struct AgendaView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let store = model.calendar
        let groups = (0..<14).map { offset -> (day: Date, events: [CalendarEvent]) in
            let day = store.selectedDay.adding(days: offset)
            let events = store.events(on: day).sorted { ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start) }
            return (day, events)
        }
        EventGroupList(groups: groups, emptyTitle: "Nothing Scheduled")
    }
}

struct SearchResultsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let results = model.calendar.searchResults {
            let byDay = Dictionary(grouping: results) { $0.start.startOfDay }
            let groups = byDay.keys.sorted().map { (day: $0, events: (byDay[$0] ?? []).sorted { $0.start < $1.start }) }
            EventGroupList(groups: groups, emptyTitle: "No Events Match “\(model.calendar.query)”")
        } else {
            ProgressView("Searching…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
