import SwiftUI

/// The middle column in list mode: the period, the filters with counts, and the controls for
/// answering the selected invitations.
struct AppointmentFilterColumn: View {
    @Environment(AppModel.self) private var model
    @State private var pending: MeetingResponse?

    var body: some View {
        @Bindable var list = model.appointments
        let selected = list.events(withIDs: list.selection)
        let answerable = CalendarStore.responseTargets(selected, wholeSeries: list.options.wholeSeries).count

        // The column scrolls when the window is short; otherwise the Respond box grows to fill it.
        GeometryReader { viewport in
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Picker("Show", selection: $list.period) {
                    ForEach(AppointmentList.Period.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu)

                VStack(alignment: .leading, spacing: 2) {
                    SectionTitle("Filter").padding(.leading, 8).padding(.bottom, 4)
                    ForEach(AppointmentList.Filter.allCases) { filter in
                        Button {
                            list.filter = filter
                        } label: {
                            HStack {
                                Label(filter.title, systemImage: filter.symbol)
                                Spacer()
                                Text(list.count(for: filter), format: .number)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(list.filter == filter ? AnyShapeStyle(.selection) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(list.filter == filter ? .isSelected : [])
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle(list.selection.isEmpty ? "Respond" : "Respond to \(answerable) Selected")
                    HStack(spacing: 6) {
                        ForEach(MeetingResponse.allCases) { option in
                            Button {
                                if answerable > 1 { pending = option } else { respond(option) }
                            } label: {
                                Label(option.title, systemImage: option.symbol)
                                    .labelStyle(.titleOnly)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity)
                            }
                            .controlSize(.large)
                        }
                    }
                    .disabled(answerable == 0 || list.progress != nil)

                    Toggle("Send my response to the organizer", isOn: $list.options.notifyOrganizer)
                    Toggle("Answer the whole series for repeating meetings", isOn: $list.options.wholeSeries)
                    TextEditor(text: $list.options.comment)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(minHeight: 70, maxHeight: .infinity)
                        .background(.background.opacity(0.6), in: .rect(cornerRadius: 8))
                        .overlay(alignment: .topLeading) {
                            if list.options.comment.isEmpty {
                                Text("Message to the organizer (optional)")
                                    .foregroundStyle(.tertiary)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .allowsHitTesting(false)
                            }
                        }
                        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.separator) }
                        .disabled(!list.options.notifyOrganizer)
                        .opacity(list.options.notifyOrganizer ? 1 : 0.5)
                        .accessibilityLabel("Message to the organizer")

                    if let progress = list.progress {
                        ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1))) {
                            Text("Responding… \(progress.done) of \(progress.total)")
                        }
                    } else if let message = list.resultMessage {
                        Text(message)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    } else if list.selection.isEmpty {
                        Text("Select one or more invitations in the list (⌘A selects all), or use the buttons on a row.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else if answerable == 0 {
                        Text("Your own and cancelled meetings can't be answered.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
            }
            .padding(14)
            .frame(minHeight: viewport.size.height, alignment: .top)
        }
        }
        .confirmationDialog(confirmationTitle(answerable), isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            presenting: pending) { option in
            Button("\(option.title) \(answerable)", role: option == .decline ? .destructive : nil) { respond(option) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(model.appointments.options.notifyOrganizer
                 ? "Each organizer will be sent your response."
                 : "Your calendar will be updated without notifying the organizers.")
        }
    }

    private func confirmationTitle(_ count: Int) -> String {
        guard let pending else { return "" }
        let series = model.appointments.options.wholeSeries ? " (whole series where they repeat)" : ""
        return "\(pending.title) \(count) invitations\(series)?"
    }

    private func respond(_ option: MeetingResponse) {
        let list = model.appointments
        Task { await list.respond(option, to: list.events(withIDs: list.selection)) }
    }
}

/// The appointments as a table with sortable columns, with the selected one's details below it.
struct AppointmentTableView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("appointmentShowDetails") private var showDetails = true

    var body: some View {
        @Bindable var list = model.appointments
        let rows = list.rows(matching: model.calendar.query)
        let single = list.selection.count == 1 ? list.events(withIDs: list.selection).first : nil

        Group {
            if !list.hasLoaded {
                if let error = list.error {
                    LoadFailureView(title: "Couldn't Load Appointments", message: error) { Task { await list.load() } }
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                VStack(spacing: 0) {
                    // Details go under the table rather than beside it, so the columns keep their width.
                    VSplitView {
                        table(rows, list: list)
                            .overlay { emptyState(rows, list: list) }
                            .frame(minHeight: 160, maxHeight: .infinity)
                        if showDetails, let single {
                            EventDetailView(event: single)
                                .id(single.id)
                                .frame(minHeight: 200, idealHeight: 320, maxHeight: .infinity)
                        }
                    }
                    Divider()
                    HStack {
                        Text("\(rows.count) of \(list.events.count) appointments")
                        if list.selection.count > 1 { Text("· \(list.selection.count) selected") }
                        Spacer()
                        if list.isLoading { ProgressView().controlSize(.small) }
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                }
            }
        }
        .toolbar {
            ToolbarItem {
                Toggle("Details", systemImage: "rectangle.bottomhalf.inset.filled", isOn: $showDetails)
                    .help("Show the selected appointment's details")
            }
        }
        .task(id: "\(list.period.rawValue)#\(model.calendar.revision)") { await list.load() }
    }

    @ViewBuilder private func emptyState(_ rows: [CalendarEvent], list: AppointmentList) -> some View {
        if rows.isEmpty {
            ContentUnavailableView(list.filter == .needsResponse ? "Nothing Waiting for a Response" : "No Appointments",
                                   systemImage: list.filter == .needsResponse ? "checkmark.circle" : "calendar",
                                   description: Text("\(list.filter.title) · \(list.period.title)"))
        }
    }

    private func table(_ rows: [CalendarEvent], list: AppointmentList) -> some View {
        @Bindable var list = list
        return Table(rows, selection: $list.selection, sortOrder: $list.sortOrder) {
            TableColumn("Subject", value: \.subject) { event in
                HStack(spacing: 6) {
                    Circle().fill(model.calendar.color(for: event)).frame(width: 8, height: 8)
                    Text(event.subject)
                        .strikethrough(event.isCancelled)
                        .fontWeight(event.needsResponse ? .semibold : .regular)
                        .lineLimit(1)
                    if event.isRecurring { Image(systemName: "repeat").font(.caption2).foregroundStyle(.secondary) }
                    if event.joinURL != nil { Image(systemName: "video").font(.caption2).foregroundStyle(.secondary) }
                    if let clashes = list.conflicts[event.id] { ConflictFlag(subjects: clashes) }
                }
                .help(event.subject)
            }
            .width(min: 150, ideal: 230)
            TableColumn("When", value: \.start) { event in
                Text(event.isAllDay ? event.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
                     : event.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()))
                    .monospacedDigit()
            }
            .width(min: 120, ideal: 160)
            TableColumn("Response", value: \.responseRank) { event in
                ResponseBadge(event: event)
            }
            .width(min: 90, ideal: 115)
            TableColumn("Respond") { event in
                RowResponseButtons(model: model, event: event)
            }
            .width(84)
            TableColumn("Length", value: \.duration) { event in
                Text(event.isAllDay ? "All day" : Formats.duration(event.duration))
                    .foregroundStyle(.secondary)
            }
            .width(min: 50, ideal: 70, max: 100)
            TableColumn("Organizer", value: \.organizerName) { event in
                Text(event.isOrganizer ? "Me" : event.organizerName).lineLimit(1)
            }
            .width(min: 80, ideal: 130)
            TableColumn("Location", value: \.locationName) { event in
                Text(event.locationName).foregroundStyle(.secondary).lineLimit(1)
            }
            .width(min: 60, ideal: 130)
        }
        .contextMenu(forSelectionType: CalendarEvent.ID.self) { ids in
            let chosen = list.events(withIDs: ids)
            let answerable = CalendarStore.responseTargets(chosen, wholeSeries: list.options.wholeSeries).count
            if answerable > 0, chosen.count > 1 {
                ForEach(MeetingResponse.allCases) { option in
                    Button(answerable > 1 ? "\(option.title) \(answerable) Invitations" : option.title, systemImage: option.symbol) {
                        Task { await list.respond(option, to: chosen) }
                    }
                }
                Divider()
            }
            if chosen.count == 1, let event = chosen.first {
                Button("Show in Day View", systemImage: "calendar.day.timeline.left") { showInDay(event) }
                EventMenu(model: model, event: event)
            }
        } primaryAction: { ids in
            if let event = list.events(withIDs: ids).first, ids.count == 1 { showInDay(event) }
        }
    }

    private func showInDay(_ event: CalendarEvent) {
        model.calendar.selectedDay = event.start.startOfDay
        model.show(event)
    }
}

private struct ResponseBadge: View {
    let event: CalendarEvent

    var body: some View {
        Label(event.responseTitle, systemImage: symbol)
            .foregroundStyle(tint)
            .lineLimit(1)
    }

    private var symbol: String {
        if event.isCancelled { return "calendar.badge.minus" }
        if event.isOrganizer { return "person.crop.circle" }
        switch event.response {
        case "Accepted": return "checkmark.circle.fill"
        case "TentativelyAccepted": return "questionmark.circle.fill"
        case "Declined": return "xmark.circle.fill"
        default: return "envelope.badge"
        }
    }

    private var tint: AnyShapeStyle {
        if event.isCancelled || event.isOrganizer { return AnyShapeStyle(.secondary) }
        switch event.response {
        case "Accepted": return AnyShapeStyle(.green)
        case "TentativelyAccepted": return AnyShapeStyle(.orange)
        case "Declined": return AnyShapeStyle(.red)
        default: return AnyShapeStyle(Color.accentColor)
        }
    }
}

/// Accept, Tentative and Decline for one row, using the options set beside the list.
private struct RowResponseButtons: View {
    /// Passed in rather than read from the environment: table cells created after the table
    /// first appears don't inherit the window's environment objects.
    let model: AppModel
    let event: CalendarEvent

    var body: some View {
        if event.canRespond {
            HStack(spacing: 6) {
                ForEach(MeetingResponse.allCases) { option in
                    let isCurrent = event.response == option.status
                    Button(option.title, systemImage: isCurrent ? option.symbol + ".fill" : option.symbol) {
                        model.respond(option, to: [event], inList: true)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(isCurrent ? AnyShapeStyle(tint(option)) : AnyShapeStyle(.secondary))
                    .help(option.title)
                }
            }
            .disabled(model.appointments.progress != nil)
        }
    }

    private func tint(_ option: MeetingResponse) -> Color {
        switch option {
        case .accept: .green
        case .tentative: .orange
        case .decline: .red
        }
    }
}
