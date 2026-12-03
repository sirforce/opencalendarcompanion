import SwiftUI

/// Free/busy for everyone invited to a meeting, with times when all are free. Depending on how
/// it is opened it creates a meeting, edits or moves one you organize, or lets you propose
/// another time for one you were invited to.
struct ScheduleSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let event: CalendarEvent
    let attendees: [Attendee]
    let mode: Mode
    /// The notes the meeting had when editing began.
    private let originalNotes: String

    enum Mode {
        /// Creating a meeting.
        case new
        /// Changing the details of a meeting you organize.
        case edit
        /// An existing meeting's free/busy: move it if it's yours, or propose a time if it isn't.
        case view
    }

    private var isNew: Bool { mode == .new }
    /// New and edited meetings show the full form beside the scheduler.
    private var showsForm: Bool { mode != .view }

    @State private var subject = ""
    @State private var required: [Recipient] = []
    @State private var optional: [Recipient] = []
    @State private var location = ""
    @State private var notesEditor = RichTextController()
    @State private var isTeamsMeeting = true
    @State private var start: Date
    @State private var durationMinutes: Int
    @State private var fullDay = false
    @State private var freeBusy: FreeBusy?
    @State private var loadError: String?
    @State private var isSaving = false
    @State private var saveError: String?
    @State private var proposalResponse = MeetingResponse.tentative
    @State private var proposalComment = ""
    @State private var confirmingDiscard = false
    @State private var isAllDay = false
    @State private var repeats: Recurrence.Frequency?
    @State private var repeatEnd = RepeatEnd.never
    @State private var repeatCount = 10
    @State private var repeatUntil = Date().adding(days: 90)
    @State private var rooms: [Recipient] = []
    @State private var availableRooms: [Recipient]?
    @State private var showingRooms = false
    @State private var roomSearch = ""

    private enum RepeatEnd: String, CaseIterable, Identifiable {
        case never = "No end date", count = "After", date = "On"
        var id: String { rawValue }
    }

    private var recurrence: Recurrence? {
        guard let repeats else { return nil }
        let end: Recurrence.End = switch repeatEnd {
        case .never: .never
        case .count: .after(repeatCount)
        case .date: .on(repeatUntil)
        }
        return Recurrence(frequency: repeats, end: end)
    }
    /// The width available to the time slots, measured so they can stretch to fill a wide dialog.
    @State private var gridWidth: CGFloat = 600

    private static let slotMinutes = 30
    private static let nameWidth: CGFloat = 140
    private static let minimumCellWidth: CGFloat = 26
    private static let rowHeight: CGFloat = 22

    /// A new meeting, starting at the next half hour.
    init(newMeetingWith required: [Recipient], optional: [Recipient] = [], subject: String = "") {
        let step = 1800.0
        let next = Date(timeIntervalSinceReferenceDate: (Date().timeIntervalSinceReferenceDate / step).rounded(.up) * step)
        var placeholder = CalendarEvent(id: "new-meeting", subject: subject, start: next, end: next.addingTimeInterval(step))
        placeholder.isOrganizer = true
        event = placeholder
        attendees = []
        mode = .new
        originalNotes = ""
        _subject = State(initialValue: subject)
        _required = State(initialValue: required)
        _optional = State(initialValue: optional)
        _start = State(initialValue: next)
        _durationMinutes = State(initialValue: 30)
    }

    init(event: CalendarEvent, attendees: [Attendee]) {
        self.event = event
        self.attendees = attendees
        mode = .view
        originalNotes = ""
        _start = State(initialValue: event.start)
        _durationMinutes = State(initialValue: max(15, Int(event.duration / 60)))
    }

    /// Editing a meeting you organize, starting from what it has now.
    init(editing event: CalendarEvent, attendees: [Attendee], notes: String) {
        self.event = event
        self.attendees = attendees
        mode = .edit
        originalNotes = notes
        func people(_ type: String) -> [Recipient] {
            attendees.filter { $0.type == type && $0.email?.lowercased() != event.organizerEmail?.lowercased() }
                .compactMap { attendee in attendee.email.flatMap { Recipient.isValid($0) ? Recipient(name: attendee.name, email: $0) : nil } }
        }
        _subject = State(initialValue: event.subject)
        _required = State(initialValue: people("Required"))
        _optional = State(initialValue: people("Optional"))
        _location = State(initialValue: event.location ?? "")
        _isTeamsMeeting = State(initialValue: event.joinURL != nil)
        _start = State(initialValue: event.start)
        _durationMinutes = State(initialValue: max(15, Int(event.duration / 60)))
    }

    private struct Invitee: Identifiable {
        var name: String
        var email: String
        var id: String { email.lowercased() }
    }

    private var day: Date { start.startOfDay }
    private var end: Date { start.addingTimeInterval(Double(durationMinutes * 60)) }
    private var timeChanged: Bool { start != event.start || end != event.end }
    private var hasChanged: Bool { isNew || timeChanged || (mode == .edit && !changes.isEmpty) }
    /// Whether this is your meeting to set the time of: always for a new one, otherwise only the organizer's.
    private var canReschedule: Bool { isNew || (event.isOrganizer && !event.isAllDay && !event.isCancelled) }
    /// Whether you can suggest another time to the organizer.
    private var canPropose: Bool { mode == .view && !event.isOrganizer && !event.isAllDay && !event.isCancelled }
    private var canPickTime: Bool { canReschedule || canPropose }
    /// Notes can be rewritten only when there is no join link in them to lose.
    private var canEditNotes: Bool { isNew || event.joinURL == nil }

    /// What the edit form would change, compared with the meeting as it is.
    private var changes: MeetingChanges {
        var result = MeetingChanges()
        guard mode == .edit else { return result }
        let title = subject.trimmingCharacters(in: .whitespaces)
        if title != event.subject, !title.isEmpty { result.subject = title }
        let place = location.trimmingCharacters(in: .whitespaces)
        if place != (event.location ?? "") { result.location = place }
        if timeChanged {
            result.start = start
            result.end = end
        }
        func addresses(_ people: [Recipient]) -> Set<String> { Set(people.map(\.id)) }
        func original(_ type: String) -> Set<String> {
            Set(attendees.filter { $0.type == type && $0.email?.lowercased() != event.organizerEmail?.lowercased() }.compactMap { $0.email?.lowercased() })
        }
        if addresses(required) != original("Required") || addresses(optional) != original("Optional") {
            // Rooms and other resources stay on the meeting untouched.
            result.attendees = required.map { Attendee(name: $0.label, email: $0.email, type: "Required", response: "None") }
                + optional.map { Attendee(name: $0.label, email: $0.email, type: "Optional", response: "None") }
                + attendees.filter { $0.type == "Resource" }
        }
        if canEditNotes, notesEditor.textView != nil,
           notesEditor.attributedText.string.trimmingCharacters(in: .whitespacesAndNewlines) != originalNotes.trimmingCharacters(in: .whitespacesAndNewlines) {
            result.notesHTML = notesEditor.isEmpty ? "" : notesEditor.html
        }
        return result
    }

    /// Whether closing now would throw away something the user typed.
    private var hasUnsavedWork: Bool {
        switch mode {
        case .new: !subject.isEmpty || !required.isEmpty || !optional.isEmpty || !rooms.isEmpty || !location.isEmpty || !notesEditor.isEmpty
        case .edit: !changes.isEmpty
        case .view: false
        }
    }

    private func close() {
        if hasUnsavedWork, !isSaving { confirmingDiscard = true } else { dismiss() }
    }
    private var taken: Set<String> { Set((required + optional).map(\.id)) }

    /// You first, then the organizer, then everyone invited, each once.
    private var invitees: [Invitee] {
        var seen = Set<String>()
        var result: [Invitee] = []
        func add(_ name: String, _ email: String?) {
            guard let email, Recipient.isValid(email), seen.insert(email.lowercased()).inserted else { return }
            result.append(Invitee(name: name, email: email))
        }
        let me = model.auth?.account ?? (model.isDemo ? "you@example.com" : nil)
        if showsForm {
            add("You", me)
            for person in required + optional + rooms { add(person.label, person.email) }
            return result
        }
        if event.isOrganizer { add("You", event.organizerEmail ?? me) } else { add("You", me) }
        if !event.isOrganizer { add(event.organizer ?? event.organizerEmail ?? "Organizer", event.organizerEmail) }
        for attendee in attendees { add(attendee.name, attendee.email) }
        return result
    }

    /// The half-hour slots of the day that are shown: working hours, stretched to include the chosen time.
    private var visibleSlots: Range<Int> {
        if fullDay { return 0..<48 }
        let calendar = Calendar.current
        let startSlot = (calendar.component(.hour, from: start) * 60 + calendar.component(.minute, from: start)) / Self.slotMinutes
        let endSlot = min(48, startSlot + Int((Double(durationMinutes) / Double(Self.slotMinutes)).rounded(.up)))
        // Whole hours, so every hour label sits over its own pair of half-hour cells.
        // Your working hours with an hour either side, widened to include the chosen time.
        let hours = model.calendar.workingHours
        let first = max(0, hours.start / Self.slotMinutes - 2), last = min(48, hours.end / Self.slotMinutes + 2)
        return (min(first, startSlot) / 2 * 2)..<((max(last, endSlot) + 1) / 2 * 2)
    }

    var body: some View {
        let people = invitees
        VStack(alignment: .leading, spacing: 14) {
            if showsForm {
                // Details on the left with room to write; picking the time on the right.
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(isNew ? "New Meeting" : "Edit Meeting").font(.title2.weight(.bold))
                        newMeetingFields
                    }
                    .frame(minWidth: 330, idealWidth: 420, maxWidth: 480, maxHeight: .infinity, alignment: .top)
                    Divider()
                    VStack(alignment: .leading, spacing: 12) {
                        Text("When").font(.headline)
                        controls
                        if isNew { repeatControls }
                        Divider()
                        availability(people)
                    }
                    .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(canReschedule ? "Reschedule" : canPropose ? "Propose a New Time" : "Availability")
                        .font(.title2.weight(.bold))
                    Text(event.subject).foregroundStyle(.secondary).lineLimit(1)
                }
                controls
                Divider()
                availability(people)
            }
            Divider()
            footer
        }
        .padding(20)
        .frame(minWidth: showsForm ? 880 : 560, idealWidth: showsForm ? 1180 : 860, maxWidth: .infinity,
               minHeight: showsForm ? 520 : 360, idealHeight: showsForm ? 680 : nil, maxHeight: .infinity)
        .recipientDropdownHost()
        .background(SheetBehavior { close() })
        .confirmationDialog(isNew ? "Discard this meeting?" : "Discard your changes?", isPresented: $confirmingDiscard) {
            Button(isNew ? "Discard Meeting" : "Discard Changes", role: .destructive) { dismiss() }
            Button("Keep Editing", role: .cancel) {}
        }
        .presentationSizing(.fitted)
        .task(id: "\(day.timeIntervalSince1970)#\(people.map(\.id).joined(separator: ","))") { await load(people) }
    }

    /// The free/busy grid with its key and what it means for the chosen time.
    @ViewBuilder private func availability(_ people: [Invitee]) -> some View {
        if let loadError {
            LoadFailureView(title: "Couldn't Load Free/Busy", message: loadError) { Task { await load(people) } }
                .frame(minHeight: 200)
        } else if let freeBusy {
            let wanted = min(360, CGFloat(people.count) * 25 + 34)
            ScrollView(.vertical) {
                grid(people, freeBusy)
            }
            // Room for everyone up to a point; beyond that it scrolls, and the dialog can be made taller.
            .frame(minHeight: min(wanted, 190), idealHeight: wanted, maxHeight: .infinity)
            legend
            summary(people, freeBusy)
        } else {
            ProgressView("Loading free/busy…")
                .frame(maxWidth: .infinity, minHeight: 200, maxHeight: .infinity)
        }
    }

    /// Lets the dialog be resized by its edges, which sheets don't allow on their own, and
    /// closes it on Esc wherever the keyboard focus is (a date field would otherwise swallow it).
    private struct SheetBehavior: NSViewRepresentable {
        let close: () -> Void

        final class Coordinator {
            var monitor: Any?
            var close: () -> Void = {}
        }

        func makeCoordinator() -> Coordinator { Coordinator() }

        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            let coordinator = context.coordinator
            coordinator.close = close
            coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak view] event in
                // 53 is the Escape key. Only act for the dialog that is in front.
                guard event.keyCode == 53, let window = view?.window, window.isKeyWindow else { return event }
                coordinator.close()
                return nil
            }
            return view
        }

        func updateNSView(_ view: NSView, context: Context) {
            context.coordinator.close = close
            Task { view.window?.styleMask.insert(.resizable) }
        }

        static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
            if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
            coordinator.monitor = nil
        }
    }

    // MARK: New meeting

    private var newMeetingFields: some View {
        VStack(spacing: 0) {
            fieldRow("Title:") {
                TextField("", text: $subject, prompt: Text("What is it about?"))
                    .textFieldStyle(.plain)
                    .accessibilityLabel("Title")
            }
            Divider()
            RecipientField(label: "Required:", recipients: $required, taken: taken, labelWidth: 70)
            Divider()
            RecipientField(label: "Optional:", recipients: $optional, taken: taken, labelWidth: 70)
            Divider()
            fieldRow("Where:") {
                TextField("", text: $location, prompt: Text(isTeamsMeeting ? "Room or place (a Teams link is added)" : "Room or place"))
                    .textFieldStyle(.plain)
                    .accessibilityLabel("Location")
                if isNew {
                    roomMenu
                    Toggle("Teams meeting", isOn: $isTeamsMeeting)
                        .toggleStyle(.checkbox)
                        .fixedSize()
                } else if event.joinURL != nil {
                    Label("Online meeting", systemImage: "video").foregroundStyle(.secondary).fixedSize()
                }
            }
            Divider()
            // Notes get whatever height is left: an agenda needs more than a line.
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    Text("Notes and agenda")
                        .foregroundStyle(.secondary)
                        .padding(.leading, 8)
                    Spacer()
                }
                .padding(.top, 8)
                if canEditNotes {
                    FormattingBar(controller: notesEditor)
                        .padding(.horizontal, -6)
                    RichTextEditor(controller: notesEditor, initialText: originalNotes)
                        .frame(minHeight: 150, maxHeight: .infinity)
                        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
                } else {
                    // Rewriting the notes of an online meeting would drop its join details.
                    ScrollView {
                        Text(originalNotes.isEmpty ? "No notes." : originalNotes)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                    }
                    .frame(minHeight: 120, maxHeight: .infinity)
                    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
                    .padding(.top, 6)
                    Text("Notes on an online meeting hold its join details, so they are kept as they are. Edit them in Outlook.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    /// A searchable list of your organization's rooms; a chosen room is invited and shown in the free/busy grid.
    private var roomMenu: some View {
        Button {
            showingRooms = true
        } label: {
            Label(rooms.isEmpty ? "Rooms" : rooms.map(\.label).joined(separator: ", "), systemImage: "door.left.hand.open")
                .lineLimit(1)
        }
        .buttonStyle(.borderless)
        .frame(maxWidth: 180, alignment: .trailing)
        .help("Book a room and see when it's free")
        .popover(isPresented: $showingRooms, arrowEdge: .bottom) {
            let matches = (availableRooms ?? []).filter { roomSearch.isEmpty || $0.label.localizedCaseInsensitiveContains(roomSearch) }
            VStack(spacing: 0) {
                TextField("Search \(availableRooms?.count ?? 0) rooms", text: $roomSearch)
                    .textFieldStyle(.roundedBorder)
                    .padding(10)
                Divider()
                if availableRooms == nil {
                    ProgressView("Loading rooms…").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if matches.isEmpty {
                    ContentUnavailableView(roomSearch.isEmpty ? "No Rooms Listed" : "No Rooms Match", systemImage: "door.left.hand.closed")
                } else {
                    List(matches.prefix(300)) { room in
                        Toggle(room.label, isOn: Binding(get: { rooms.contains(room) }, set: { isOn in
                            if isOn { rooms.append(room) } else { rooms.removeAll { $0 == room } }
                        }))
                        .help(room.email)
                    }
                }
            }
            .frame(width: 340, height: 380)
        }
        .task {
            guard availableRooms == nil else { return }
            availableRooms = (try? await model.calendar.rooms()) ?? []
        }
    }

    /// All-day and repeat options for a new meeting.
    private var repeatControls: some View {
        HStack(spacing: 10) {
            Toggle("All day", isOn: $isAllDay)
                .toggleStyle(.checkbox)
                .fixedSize()
            Picker("Repeat", selection: $repeats) {
                Text("Doesn't repeat").tag(Recurrence.Frequency?.none)
                ForEach(Recurrence.Frequency.allCases) { Text($0.title).tag(Recurrence.Frequency?.some($0)) }
            }
            .labelsHidden()
            .fixedSize()
            if repeats != nil {
                Picker("Ends", selection: $repeatEnd) {
                    ForEach(RepeatEnd.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                switch repeatEnd {
                case .never: EmptyView()
                case .count:
                    Stepper("\(repeatCount) times", value: $repeatCount, in: 2...200)
                        .fixedSize()
                case .date:
                    DatePicker("Until", selection: $repeatUntil, in: start..., displayedComponents: .date)
                        .labelsHidden()
                        .fixedSize()
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func fieldRow(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 70, alignment: .trailing)
            content()
        }
        .padding(.vertical, 6)
    }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: 10) {
            Button("Previous Day", systemImage: "chevron.left") { start = start.adding(days: -1) }
                .labelStyle(.iconOnly)
            DatePicker("Day", selection: $start, displayedComponents: .date)
                .labelsHidden()
            Button("Next Day", systemImage: "chevron.right") { start = start.adding(days: 1) }
                .labelStyle(.iconOnly)
            DatePicker("Start", selection: $start, displayedComponents: .hourAndMinute)
                .labelsHidden()
                .disabled(!canPickTime || isAllDay)
            Picker("Length", selection: $durationMinutes) {
                ForEach(Array(Set([15, 30, 45, 60, 90, 120, durationMinutes])).sorted(), id: \.self) { minutes in
                    Text(Formats.duration(Double(minutes * 60))).tag(minutes)
                }
            }
            .labelsHidden()
            .fixedSize()
            .disabled(!canPickTime || isAllDay)
            Spacer(minLength: 8)
            Toggle("Show the whole day", isOn: $fullDay)
                .toggleStyle(.checkbox)
                .fixedSize()
        }
    }

    // MARK: Grid

    /// Names stay put on the left; the time slots scroll sideways beside them when they don't fit.
    private func grid(_ people: [Invitee], _ freeBusy: FreeBusy) -> some View {
        let slots = Array(visibleSlots)
        let first = freeBusy.slotIndex(for: start)
        let chosen = first..<max(first + 1, freeBusy.slotIndex(for: end.addingTimeInterval(-1)) + 1)
        let cell = max(Self.minimumCellWidth, ((gridWidth - 2) / CGFloat(max(slots.count, 1))).rounded(.down) - 1)
        return HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Color.clear.frame(height: 14)
                ForEach(people) { person in
                    Text(person.name)
                        .lineLimit(1)
                        .frame(width: Self.nameWidth - 8, height: Self.rowHeight, alignment: .leading)
                        .help(person.email)
                }
            }
            .frame(width: Self.nameWidth, alignment: .leading)

            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 1) {
                            ForEach(slots.filter { $0.isMultiple(of: 2) }, id: \.self) { slot in
                                Text(freeBusy.date(ofSlot: slot).formatted(.dateTime.hour()))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .frame(width: cell * 2 + 1, height: 14, alignment: .leading)
                                    .id(slot)
                            }
                        }
                        ForEach(people) { person in
                            let statuses = freeBusy.people[person.id]
                            HStack(spacing: 1) {
                                ForEach(slots, id: \.self) { slot in
                                    let status = statuses.flatMap { $0.indices.contains(slot) ? $0[slot] : nil } ?? .unknown
                                    Rectangle()
                                        .fill(Self.color(status))
                                        .overlay { if chosen.contains(slot) { Color.accentColor.opacity(0.28) } }
                                        .overlay(alignment: .top) { if chosen.contains(slot) { Color.accentColor.frame(height: 2) } }
                                        .frame(width: cell, height: Self.rowHeight)
                                        .contentShape(.rect)
                                        .onTapGesture { if canPickTime { start = freeBusy.date(ofSlot: slot) } }
                                        .help("\(person.name): \(status.title) at \(freeBusy.date(ofSlot: slot).shortTime)")
                                        .accessibilityLabel("\(person.name), \(freeBusy.date(ofSlot: slot).shortTime), \(status.title)")
                                }
                            }
                        }
                    }
                    .padding(.bottom, 12)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
                // Keep the chosen time in view when the range of hours shown changes.
                .onChange(of: fullDay, initial: true) { reveal(first, in: slots, proxy) }
                .onChange(of: start) { reveal(freeBusy.slotIndex(for: start), in: slots, proxy) }
            }
        }
    }

    private func reveal(_ slot: Int, in slots: [Int], _ proxy: ScrollViewProxy) {
        let hour = slot / 2 * 2
        guard slots.contains(hour) else { return }
        Task { withAnimation { proxy.scrollTo(hour, anchor: .center) } }
    }

    private static func color(_ status: BusyStatus) -> Color {
        switch status {
        case .free: Color.green.opacity(0.22)
        case .elsewhere: Color.teal.opacity(0.45)
        case .tentative: Color.orange.opacity(0.6)
        case .busy: Color(hex: 0x0078D4).opacity(0.85)
        case .outOfOffice: Color.purple.opacity(0.8)
        case .unknown: Color.gray.opacity(0.18)
        }
    }

    private var legend: some View {
        HStack(spacing: 14) {
            ForEach([BusyStatus.free, .tentative, .busy, .outOfOffice, .elsewhere, .unknown], id: \.rawValue) { status in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(Self.color(status)).frame(width: 12, height: 12)
                    Text(status.title)
                }
            }
            Spacer()
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2).fill(Color.accentColor.opacity(0.5)).frame(width: 12, height: 12)
                Text(isNew ? "This meeting" : canPickTime ? (timeChanged ? "New time" : "Current time") : "Meeting time")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder private func summary(_ people: [Invitee], _ freeBusy: FreeBusy) -> some View {
        let clashes = people.filter { person in
            guard let status = freeBusy.status(of: person.email, from: start, to: end) else { return false }
            return !(status.isAvailable || status == .unknown)
        }
        let unknown = people.filter { (freeBusy.status(of: $0.email, from: start, to: end) ?? .unknown) == .unknown }
        VStack(alignment: .leading, spacing: 8) {
            if clashes.isEmpty {
                Label("Everyone with a shared calendar is free at \(start.shortTime).", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Label("\(clashes.count) of \(people.count) can't make \(start.shortTime): \(Self.names(clashes))",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help(clashes.map(\.name).joined(separator: "\n"))
            }
            if !unknown.isEmpty {
                Text("No free/busy for \(Self.names(unknown)).")
                    .help(unknown.map(\.name).joined(separator: "\n"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if canPickTime {
                let window = DateInterval(start: max(freeBusy.date(ofSlot: visibleSlots.lowerBound), Date()),
                                          end: max(freeBusy.date(ofSlot: visibleSlots.upperBound), Date()))
                let openings = freeBusy.openings(lasting: Double(durationMinutes * 60), for: people.map(\.email), within: Self.aligned(window))
                HStack(spacing: 6) {
                    Text(openings.isEmpty ? "No time this day suits everyone." : "Everyone is free at:")
                        .foregroundStyle(.secondary)
                    ForEach(openings, id: \.self) { opening in
                        Button(opening.shortTime) { start = opening }
                            .buttonStyle(.bordered)
                            .tint(opening == start ? .accentColor : nil)
                    }
                }
                .font(.callout)
            }
        }
    }

    /// A few names, then how many more; "Last, First" names are kept whole by using semicolons.
    private static func names(_ people: [Invitee], limit: Int = 3) -> String {
        let shown = people.prefix(limit).map(\.name).joined(separator: "; ")
        return people.count > limit ? "\(shown) and \(people.count - limit) more" : shown
    }

    /// Rounds a window's start up to the next half hour, so suggestions land on tidy times.
    private static func aligned(_ window: DateInterval) -> DateInterval {
        let step = Double(slotMinutes * 60)
        let rounded = Date(timeIntervalSinceReferenceDate: (window.start.timeIntervalSinceReferenceDate / step).rounded(.up) * step)
        return DateInterval(start: min(rounded, window.end), end: window.end)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                let when = "\(start.formatted(.dateTime.weekday(.wide).month().day())), \((start..<end).formatted(.interval.hour().minute()))"
                if let saveError {
                    Label(saveError, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                } else if isNew {
                    Text(isAllDay ? "\(start.formatted(.dateTime.weekday(.wide).month().day())), all day." : "\(when).")
                    if let repeats { Text("Repeats \(repeats.title.lowercased()).") }
                    Text(required.isEmpty && optional.isEmpty ? "Nobody is invited, so this just goes on your calendar." : "Invitations are sent when you click Send.")
                } else if mode == .edit {
                    Text(hasChanged ? "\(when). Everyone invited is sent the update." : "Nothing changed yet.")
                    if event.isRecurring { Text("Only this meeting in the series changes.") }
                } else if canReschedule {
                    Text(hasChanged ? "Move to \(when). Everyone invited is sent the update." : "Pick a new time above or click the grid.")
                    if event.isRecurring { Text("Only this meeting in the series moves.") }
                } else if canPropose {
                    Text(timeChanged ? "Suggest \(when) to \(event.organizer ?? "the organizer")." : "Pick another time above or click the grid to suggest it to the organizer.")
                } else if event.isAllDay {
                    Text("All-day events can be moved in Outlook.")
                } else {
                    Text("This meeting can't be changed.")
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            Spacer()
            if canPropose, timeChanged {
                // A proposal travels with your answer: tentative, or a decline.
                Picker("Answer", selection: $proposalResponse) {
                    Text("Tentative").tag(MeetingResponse.tentative)
                    Text("Decline").tag(MeetingResponse.decline)
                }
                .labelsHidden()
                .fixedSize()
                .help("Your answer to the meeting as it stands")
                TextField("Message (optional)", text: $proposalComment)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
            }
            Button(canPickTime ? "Cancel" : "Done") { close() }
                .keyboardShortcut(.cancelAction)
            if canPickTime {
                Button {
                    save()
                } label: {
                    if isSaving {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(actionTitle)
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(isSaving || (canPropose ? !timeChanged : !hasChanged) || (showsForm && subject.trimmingCharacters(in: .whitespaces).isEmpty))
            }
        }
    }

    private var actionTitle: String {
        switch mode {
        case .new: required.isEmpty && optional.isEmpty && rooms.isEmpty ? "Create" : "Send"
        case .edit: "Save"
        case .view: canPropose ? "Propose New Time" : "Reschedule"
        }
    }

    // MARK: Actions

    private func load(_ people: [Invitee]) async {
        loadError = nil
        let from = day
        do {
            let loaded = try await model.calendar.freeBusy(for: people.map(\.email), from: from, to: from.adding(days: 1),
                                                           slotMinutes: Self.slotMinutes, ignoring: isNew ? nil : event)
            guard !Task.isCancelled else { return }
            freeBusy = loaded
        } catch is CancellationError {
        } catch {
            freeBusy = nil
            loadError = error.localizedDescription
        }
    }

    private func save() {
        isSaving = true
        saveError = nil
        Task {
            do {
                if showsForm {
                    // End editing so an address that was typed but not confirmed is added first.
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    try? await Task.sleep(for: .milliseconds(60))
                }
                switch mode {
                case .new:
                    try await model.calendar.create(NewMeeting(
                        subject: subject.trimmingCharacters(in: .whitespaces), start: start, end: end, required: required, optional: optional,
                        location: location.trimmingCharacters(in: .whitespaces), notes: notesEditor.isEmpty ? "" : notesEditor.html,
                        notesAreHTML: true, isTeamsMeeting: isTeamsMeeting, rooms: rooms, isAllDay: isAllDay, recurrence: recurrence))
                    if model.mail.remembersRecipients { model.mail.remember(RecipientSet(to: required, cc: optional)) }
                case .edit:
                    try await model.calendar.update(event, changes: changes)
                case .view where canPropose:
                    try await model.calendar.proposeNewTime(for: event, start: start, end: end, response: proposalResponse, comment: proposalComment)
                case .view:
                    try await model.calendar.reschedule(event, start: start, end: end)
                }
                if !canPropose { model.calendar.selectedDay = start.startOfDay }
                dismiss()
            } catch {
                let what = switch mode {
                case .new: "Couldn't create the meeting. "
                case .edit: "Couldn't save the changes. "
                case .view: canPropose ? "Couldn't send the proposal. " : "Couldn't move the meeting. "
                }
                saveError = what + error.localizedDescription
            }
            isSaving = false
        }
    }
}
