import SwiftUI

/// The menu bar item: a calendar glyph, plus the next meeting and how soon it starts.
struct MenuBarLabel: View {
    let model: AppModel
    @AppStorage("showNextMeetingInMenuBar") private var showNext = true
    @Environment(\.openWindow) private var openWindow

    private var calendar: CalendarStore { model.calendar }

    var body: some View {
        Group {
            if showNext, let text = summary {
                Image(systemName: "calendar")
                Text(text)
            } else {
                Image(systemName: "calendar")
            }
        }
        // The menu bar item is always alive, so it is what lets the model reopen the main window.
        .onAppear {
            model.openMainWindow = { openWindow(id: "main") }
            model.openCompose = { openWindow(id: "compose", value: $0) }
        }
    }

    private var summary: String? {
        guard let event = calendar.upNext else { return nil }
        let wait = event.start.timeIntervalSince(calendar.now)
        guard wait < 60 * 60 else { return nil }
        let title = event.subject.count > 22 ? event.subject.prefix(21) + "…" : event.subject
        return wait <= 0 ? "\(title) · now" : "\(title) · \(Formats.duration(wait))"
    }
}

/// The compact panel under the menu bar item: what's next, today's meetings and Join buttons.
struct MenuBarPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss

    @State private var day = Date().startOfDay

    var body: some View {
        let store = model.calendar
        let events = store.events(on: day).sorted { ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start) }
        VStack(spacing: 0) {
            header
            Divider()
            if day.isSameDay(as: store.now), let next = store.upNext {
                UpNextCard(event: next) { open(next) }
                    .padding(10)
            }
            if !store.hasLoaded {
                status(store)
            } else if events.isEmpty {
                ContentUnavailableView("Nothing Scheduled", systemImage: "calendar.badge.checkmark")
                    .frame(height: 180)
            } else {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(events) { event in
                            EventRow(event: event)
                                .simultaneousGesture(TapGesture().onEnded { open(event) })
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 6)
                }
                .frame(maxHeight: 360)
            }
            Divider()
            footer
        }
        .frame(width: 380)
        .onAppear {
            day = Date().startOfDay
            Task { await store.ensure() }
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 0) {
                Text(day.isSameDay(as: model.calendar.now) ? "Today" : day.formatted(.dateTime.weekday(.wide)))
                    .font(.headline)
                Text(day.formatted(.dateTime.month(.wide).day().year()))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !day.isSameDay(as: Date()) {
                Button("Today") { day = Date().startOfDay }
                    .controlSize(.small)
            }
            Button("Previous Day", systemImage: "chevron.left") { move(-1) }
            Button("Next Day", systemImage: "chevron.right") { move(1) }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Button("Calendar", systemImage: "calendar") { showWindow(.day) }
            Button("People", systemImage: "person.2") { showWindow(.top) }
            Spacer()
            Button("Refresh", systemImage: "arrow.clockwise") { model.refresh() }
                .labelStyle(.iconOnly)
            Menu("More", systemImage: "ellipsis.circle") {
                Button("New Message") {
                    model.compose()
                    dismiss()
                }
                Button("New Meeting") {
                    model.newMeeting()
                    dismiss()
                }
                Button("Open Outlook on the Web") { Launcher.open(model.outlookWebURL) }
                Divider()
                if model.auth != nil {
                    Button("Sign In…") { model.signIn() }
                    Button("Switch Account…") { model.switchAccount() }
                    Divider()
                }
                if model.updater.isAvailable {
                    Button("Check for Updates…") {
                        NSApp.activate()
                        model.updater.checkForUpdates()
                    }
                    .disabled(!model.updater.canCheck)
                }
                Button("Settings…") {
                    NSApp.activate()
                    openSettings()
                }
                Button("Quit Open Companion") { NSApp.terminate(nil) }
            }
            .labelStyle(.iconOnly)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    @ViewBuilder private func status(_ store: CalendarStore) -> some View {
        VStack(spacing: 10) {
            if let error = store.error {
                Image(systemName: "exclamationmark.triangle").font(.title2).foregroundStyle(.secondary)
                Text(error).multilineTextAlignment(.center).foregroundStyle(.secondary)
                HStack {
                    Button("Try Again") { Task { await store.ensure(force: true) } }
                    if model.auth != nil { Button("Sign In…") { model.signIn() } }
                }
            } else {
                ProgressView()
                Text("Signing in to Microsoft 365…").foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 180)
    }

    private func move(_ days: Int) {
        day = day.adding(days: days)
        // The shared store loads the weeks around its selected day.
        model.calendar.selectedDay = day
    }

    private func open(_ event: CalendarEvent) {
        model.calendar.selectedDay = event.start.startOfDay
        showWindow(model.section.isCalendar ? model.section : .day)
        model.selectedEvent = event
    }

    private func showWindow(_ section: SidebarItem) {
        model.section = section
        openWindow(id: "main")
        NSApp.activate()
        dismiss()
    }
}

/// The meeting that is on now or next, with a large Join button.
private struct UpNextCard: View {
    @Environment(AppModel.self) private var model
    let event: CalendarEvent
    let open: () -> Void

    var body: some View {
        let now = model.calendar.now
        let started = event.start <= now
        let color = model.calendar.color(for: event)
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(started ? "Now" : "Up next · in \(Formats.duration(event.start.timeIntervalSince(now)))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(started ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                Text(event.subject)
                    .font(.headline)
                    .lineLimit(2)
                Text(([Formats.timeRange(event)] + event.subtitleParts.prefix(1)).joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if let url = event.joinURL {
                Button {
                    Launcher.join(url)
                } label: {
                    Label("Join", systemImage: "video.fill")
                        .padding(.horizontal, 4)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .help(MeetingLink.provider(for: url).joinTitle)
            }
        }
        .padding(12)
        .background(color.opacity(0.16), in: .rect(cornerRadius: 12))
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 12)
                .fill(color)
                .frame(width: 5)
        }
        .contentShape(.rect(cornerRadius: 12))
        .onTapGesture(perform: open)
    }
}
