import CoreSpotlight
import SwiftUI

struct MainWindow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 210, ideal: 230, max: 280)
        } content: {
            Group {
                if model.section == .list {
                    AppointmentFilterColumn()
                } else if model.section.isWide {
                    DayAgendaColumn()
                } else if model.section.isMail {
                    MailListColumn(invitationsOnly: model.section == .invitations)
                } else if model.section.isCalendar {
                    CalendarColumn()
                } else {
                    PeopleColumn()
                }
            }
            // The list's filters need less room than a timeline, leaving more for its table.
            .navigationSplitViewColumnWidth(min: model.section == .list ? 280 : 340, ideal: model.section == .list ? 300 : 430,
                                            max: model.section == .list ? 330 : 640)
        } detail: {
            detail
        }
        .sheet(item: $model.scheduling) { request in
            Group {
                if let event = request.event, request.isEditing {
                    ScheduleSheet(editing: event, attendees: request.attendees, notes: request.notes)
                } else if let event = request.event {
                    ScheduleSheet(event: event, attendees: request.attendees)
                } else {
                    ScheduleSheet(newMeetingWith: request.required, optional: request.optional, subject: request.subject)
                }
            }
            .environment(model)
        }
        .sheet(item: $model.cancelling) { request in
            CancelMeetingSheet(event: request.event, attendeeCount: request.attendeeCount)
                .environment(model)
        }
        .sheet(item: $model.forwarding) { event in
            ForwardSheet(event: event, model: model)
                .environment(model)
        }
        .sheet(item: $model.lateFor) { event in
            RunningLateSheet(event: event)
                .environment(model)
        }
        .confirmationDialog(responseTitle, isPresented: Binding(get: { model.pendingResponse != nil }, set: { if !$0 { model.pendingResponse = nil } }),
                            presenting: model.pendingResponse) { request in
            Button(request.response.title, role: request.response == .decline ? .destructive : nil) { model.send(request) }
            Button("Cancel", role: .cancel) {}
        } message: { request in
            let notifies = request.inList ? model.appointments.options.notifyOrganizer
                : (UserDefaults.standard.object(forKey: "notifyOrganizerOnResponse") as? Bool ?? true)
            Text((notifies ? "The organizer will be sent your response." : "Your calendar will be updated without notifying the organizer.")
                 + " You can turn this question off in Settings.")
        }
        .sheet(item: $model.forwardingMail) { message in
            ForwardSheet(message: message, model: model)
                .environment(model)
        }
        .sheet(item: $model.readingMail) { message in
            VStack(spacing: 0) {
                MailReadingView(message: message)
                Divider()
                HStack {
                    Spacer()
                    Button("Done") { model.readingMail = nil }
                        .keyboardShortcut(.cancelAction)
                }
                .padding(10)
            }
            .frame(minWidth: 640, idealWidth: 760, minHeight: 520, idealHeight: 640)
            .environment(model)
        }
        .overlay(alignment: .bottom) {
            if let notice = model.notice {
                HStack(spacing: 12) {
                    Label(notice, systemImage: model.undo == nil ? "checkmark.circle.fill" : "clock.arrow.circlepath")
                        .lineLimit(2)
                    if model.undo != nil {
                        Button("Undo") { model.performUndo() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .keyboardShortcut("z")
                    }
                }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: .capsule)
                    .shadow(radius: 8, y: 3)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .animation(.default, value: model.notice)
        .alert("Couldn't Do That", isPresented: Binding(get: { model.actionError != nil }, set: { if !$0 { model.actionError = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.actionError ?? "")
        }
        .onContinueUserActivity(CSSearchableItemActionType) { activity in
            if let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String { model.openEvent(id: id) }
        }
        .onAppear { model.openCompose = { openWindow(id: "compose", value: $0) } }
        .navigationTitle(title)
        .navigationSubtitle(model.isDemo ? "Demo data" : (model.auth?.account ?? ""))
        .searchable(text: $model.searchText, placement: .toolbar, prompt: model.section.isCalendar ? "Search events" : model.section.isMail ? "Search mail" : "Search people")
        .toolbar {
            if model.section.isCalendar, model.section != .list {
                ToolbarItemGroup(placement: .navigation) {
                    Button("Previous", systemImage: "chevron.left") { model.step(-1) }
                        .help(model.section == .week ? "Previous week" : model.section == .month ? "Previous month" : "Previous day")
                    Button("Today") { model.goToToday() }
                    Button("Next", systemImage: "chevron.right") { model.step(1) }
                        .help(model.section == .week ? "Next week" : model.section == .month ? "Next month" : "Next day")
                }
            }
            ToolbarItemGroup {
                if model.calendar.isLoading {
                    ProgressView().controlSize(.small)
                }
                Button("Refresh", systemImage: "arrow.clockwise") { model.refresh() }
                    .help("Refresh")
                Button("New Message", systemImage: "square.and.pencil") { model.compose() }
                    .help("Write an email")
                Menu("New Meeting", systemImage: "plus") {
                    Button("New Meeting…") { model.newMeeting() }
                    Divider()
                    Section("Block Focus Time") {
                        ForEach([30, 60, 90, 120], id: \.self) { minutes in
                            Button(Formats.duration(Double(minutes * 60))) { model.blockFocusTime(minutes: minutes) }
                        }
                    }
                } primaryAction: {
                    model.newMeeting()
                }
                .help("Schedule a meeting, or block the next free stretch as focus time")
            }
        }
    }

    private var responseTitle: String {
        guard let request = model.pendingResponse else { return "" }
        let what = request.events.count == 1 ? "“\(request.events[0].subject)”" : "\(request.events.count) invitations"
        return "\(request.response.title) \(what)?"
    }

    private var title: String {
        if model.section == .list { return "Appointments" }
        if model.section.isMail { return model.section.title }
        if model.section == .week {
            let start = model.calendar.selectedDay.startOfWeek
            return (start..<start.adding(days: 6)).formatted(.interval.month(.wide).day().year())
        }
        if model.section == .month { return model.calendar.selectedDay.formatted(.dateTime.month(.wide).year()) }
        if model.section.isCalendar {
            return model.calendar.selectedDay.formatted(.dateTime.weekday(.wide).month(.wide).day())
        }
        return model.section == .org ? "My Org" : "\(model.section.title) People"
    }

    @ViewBuilder private var detail: some View {
        if model.section.isMail {
            if let message = model.mail.selectedMessage {
                MailReadingView(message: message)
                    .id(message.id)
            } else {
                ContentUnavailableView("No Message Selected", systemImage: "envelope.open")
            }
        } else if model.section == .list {
            AppointmentTableView()
        } else if model.section.isWide {
            WideCalendarView(showsMonth: model.section == .month)
        } else if model.section.isCalendar {
            if let event = model.selectedEvent {
                EventDetailView(event: model.calendar.current(event))
                    .id(event.id)
            } else {
                ContentUnavailableView("No Event Selected", systemImage: "calendar",
                                       description: Text("Choose a meeting to see its details and join it."))
            }
        } else if let person = model.personPath.last {
            PersonCardView(person: person)
                .id(person.id)
        } else {
            ContentUnavailableView("No Person Selected", systemImage: "person.crop.circle",
                                   description: Text("Choose someone to see their contact card and place in the org."))
        }
    }
}

struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List(selection: selection) {
            Section("Calendar") {
                ForEach([SidebarItem.day, .week, .month, .agenda, .list]) { item in
                    Label(item.title, systemImage: item.symbol).tag(item)
                }
            }
            Section("Mail") {
                Label(SidebarItem.inbox.title, systemImage: SidebarItem.inbox.symbol)
                    .badge(model.mail.unreadCount)
                    .tag(SidebarItem.inbox)
                Label(SidebarItem.invitations.title, systemImage: SidebarItem.invitations.symbol)
                    .badge(model.mail.invitations.count)
                    .tag(SidebarItem.invitations)
            }
            Section("People") {
                ForEach([SidebarItem.top, .favorites, .recent, .org]) { item in
                    Label(item.title, systemImage: item.symbol).tag(item)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 10) {
                MonthPicker(selection: Binding(get: { model.calendar.selectedDay }, set: { day in
                    model.calendar.selectedDay = day
                    if !model.section.isCalendar { model.section = .day }
                }))
                AccountStatus()
            }
            .padding(12)
        }
    }

    private var selection: Binding<SidebarItem?> {
        Binding(get: { model.section }, set: { item in
            guard let item, item != model.section else { return }
            model.section = item
        })
    }
}

/// Shows who is signed in, or offers to sign in.
struct AccountStatus: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let auth = model.auth {
            HStack(spacing: 6) {
                switch auth.state {
                case .signedIn:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(auth.account ?? "Signed in").lineLimit(1).truncationMode(.middle)
                case .connecting, .signInVisible:
                    ProgressView().controlSize(.mini)
                    Text("Signing in…")
                case .idle:
                    Button("Sign In…") { model.signIn() }
                        .buttonStyle(.link)
                }
                Spacer(minLength: 0)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        } else {
            Label("Demo data", systemImage: "theatermasks")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A full-column message for the states where there is nothing to list yet.
struct LoadFailureView: View {
    @Environment(AppModel.self) private var model
    let title: String
    let message: String
    var retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button("Try Again", action: retry)
            if model.auth != nil {
                Button("Sign In…") { model.signIn() }
            }
        }
    }
}
