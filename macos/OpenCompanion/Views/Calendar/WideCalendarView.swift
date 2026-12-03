import SwiftUI

/// The middle column beside the week and month views: the selected day's events.
struct DayAgendaColumn: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let store = model.calendar
        let events = store.events(on: store.selectedDay).sorted { ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start) }
        VStack(spacing: 0) {
            WeekStrip()
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            Divider()
            EventGroupList(groups: [(day: store.selectedDay, events: events)], emptyTitle: "Nothing Scheduled")
        }
    }
}

/// A whole week or month at once, with the selected meeting's details beside it.
struct WideCalendarView: View {
    @Environment(AppModel.self) private var model
    let showsMonth: Bool

    @State private var events: [CalendarEvent] = []

    private var range: DateInterval {
        let day = model.calendar.selectedDay
        if showsMonth {
            let first = Calendar.current.dateInterval(of: .month, for: day)?.start ?? day
            return DateInterval(start: first.startOfWeek, end: first.startOfWeek.adding(days: 42))
        }
        return DateInterval(start: day.startOfWeek, end: day.startOfWeek.adding(days: 7))
    }

    var body: some View {
        let range = range
        HStack(spacing: 0) {
            Group {
                if showsMonth {
                    MonthGrid(model: model, start: range.start, events: events)
                } else {
                    WeekGrid(model: model, start: range.start, events: events)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let selected = model.selectedEvent {
                Divider()
                VStack(spacing: 0) {
                    HStack {
                        Spacer()
                        Button("Close Details", systemImage: "xmark") { model.selectedEvent = nil }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .padding(8)
                    }
                    EventDetailView(event: model.calendar.current(selected))
                        .id(selected.id)
                }
                .frame(width: 380)
            }
        }
        .task(id: "\(range.start.timeIntervalSince1970)#\(showsMonth)#\(model.calendar.revision)#\(model.calendar.hasLoaded)") {
            if let loaded = try? await model.calendar.events(from: range.start, to: range.end) { events = loaded }
        }
    }
}

private struct WeekGrid: View {
    let model: AppModel
    let start: Date
    let events: [CalendarEvent]

    @State private var position = ScrollPosition(edge: .top)
    private static let hourHeight: CGFloat = 48
    private static let gutter: CGFloat = 46

    var body: some View {
        let days = (0..<7).map { start.adding(days: $0) }
        let today = model.calendar.now.startOfDay
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: Self.gutter, height: 1)
                ForEach(days, id: \.self) { day in
                    Button {
                        model.calendar.selectedDay = day
                    } label: {
                        VStack(spacing: 1) {
                            Text(day.formatted(.dateTime.weekday(.abbreviated))).font(.caption).foregroundStyle(.secondary)
                            Text(day.formatted(.dateTime.day()))
                                .font(.title3.weight(day == today ? .bold : .regular))
                                .foregroundStyle(day == today ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(day.isSameDay(as: model.calendar.selectedDay) ? AnyShapeStyle(.selection) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.trailing, 8)
            // All-day events, one short stack per day.
            HStack(alignment: .top, spacing: 0) {
                Color.clear.frame(width: Self.gutter, height: 1)
                ForEach(days, id: \.self) { day in
                    VStack(spacing: 2) {
                        ForEach(CalendarStore.events(events, on: day).filter(\.isDayLong).prefix(3)) { event in
                            CalendarChip(model: model, event: event)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 1)
                }
            }
            .padding(.trailing, 8)
            .padding(.vertical, 3)
            Divider()
            ScrollView {
                HStack(alignment: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        ForEach(0..<24, id: \.self) { hour in
                            Text(hour == 0 ? "" : (Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: start) ?? start).formatted(.dateTime.hour()))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .frame(width: Self.gutter - 6, height: Self.hourHeight, alignment: .topTrailing)
                                .offset(y: -6)
                        }
                    }
                    .frame(width: Self.gutter)
                    ForEach(days, id: \.self) { day in
                        dayColumn(day)
                            .frame(maxWidth: .infinity)
                            .frame(height: 24 * Self.hourHeight)
                            .overlay(alignment: .leading) { Rectangle().fill(.separator).frame(width: 1) }
                    }
                }
                .padding(.vertical, 8)
                .padding(.trailing, 8)
            }
            .scrollPosition($position)
            .onAppear { position.scrollTo(y: CGFloat(max(0, model.calendar.workingHours.start / 60 - 1)) * Self.hourHeight) }
        }
    }

    private func minutes(_ date: Date, in day: Date) -> Double {
        if date <= day { return 0 }
        if date >= day.adding(days: 1) { return 1440 }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return Double((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
    }

    private func dayColumn(_ day: Date) -> some View {
        let timed = CalendarStore.events(events, on: day).filter { !$0.isDayLong }
            .map { (event: $0, start: minutes($0.start, in: day), end: max(minutes($0.end, in: day), minutes($0.start, in: day) + 25)) }
            .sorted { $0.start != $1.start ? $0.start < $1.start : $0.end > $1.end }
        let slots = TimelineLayout.pack(timed.map { (start: $0.start, end: $0.end) })
        return ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ForEach(0..<24, id: \.self) { _ in
                    Rectangle().fill(.separator.opacity(0.6)).frame(height: 1).frame(height: Self.hourHeight, alignment: .top)
                }
            }
            GeometryReader { geometry in
                ForEach(Array(zip(timed, slots).enumerated()), id: \.element.0.event.id) { _, pair in
                    let (item, slot) = pair
                    let width = geometry.size.width / CGFloat(slot.columns)
                    let height = max(18, (item.end - item.start) / 60 * Self.hourHeight - 2)
                    CalendarChip(model: model, event: item.event, fills: true)
                        .frame(width: width * CGFloat(slot.span) - 2, height: height)
                        .offset(x: width * CGFloat(slot.column) + 1, y: item.start / 60 * Self.hourHeight)
                }
            }
            if day.isSameDay(as: model.calendar.now) {
                Rectangle().fill(.red).frame(height: 1.5)
                    .offset(y: minutes(model.calendar.now, in: day) / 60 * Self.hourHeight)
            }
        }
    }
}

private struct MonthGrid: View {
    let model: AppModel
    let start: Date
    let events: [CalendarEvent]

    var body: some View {
        let month = Calendar.current.component(.month, from: start.adding(days: 10))
        let today = model.calendar.now.startOfDay
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { index in
                    Text(start.adding(days: index).formatted(.dateTime.weekday(.abbreviated)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 6)
            Divider()
            GeometryReader { geometry in
                let rowHeight = geometry.size.height / 6
                let visible = max(1, Int((rowHeight - 30) / 19))
                VStack(spacing: 0) {
                    ForEach(0..<6, id: \.self) { week in
                        HStack(spacing: 0) {
                            ForEach(0..<7, id: \.self) { weekday in
                                let day = start.adding(days: week * 7 + weekday)
                                let dayEvents = CalendarStore.events(events, on: day).filter { !$0.isCancelled }
                                    .sorted { ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start) }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(day.formatted(.dateTime.day()))
                                        .font(.callout.weight(day == today ? .bold : .regular))
                                        .foregroundStyle(day == today ? AnyShapeStyle(.white) : Calendar.current.component(.month, from: day) == month
                                                         ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                                        .frame(minWidth: 22, minHeight: 22)
                                        .background(day == today ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.clear), in: .circle)
                                    ForEach(dayEvents.prefix(visible)) { event in
                                        CalendarChip(model: model, event: event, showsTime: true)
                                    }
                                    if dayEvents.count > visible {
                                        Text("+\(dayEvents.count - visible) more").font(.caption2).foregroundStyle(.secondary).padding(.leading, 4)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(3)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                .background(day.isSameDay(as: model.calendar.selectedDay) ? AnyShapeStyle(.selection.opacity(0.5)) : AnyShapeStyle(.clear))
                                .overlay(alignment: .trailing) { Rectangle().fill(.separator).frame(width: 1) }
                                .contentShape(.rect)
                                .onTapGesture { model.calendar.selectedDay = day }
                                .accessibilityElement(children: .contain)
                                .accessibilityLabel(day.formatted(date: .complete, time: .omitted) + ", \(dayEvents.count) events")
                            }
                        }
                        .frame(height: rowHeight)
                        .overlay(alignment: .bottom) { Rectangle().fill(.separator).frame(height: 1) }
                    }
                }
            }
        }
    }
}

/// A small coloured block for one event in the week and month views.
private struct CalendarChip: View {
    let model: AppModel
    let event: CalendarEvent
    /// Fills its frame, for the week view's timed blocks.
    var fills = false
    var showsTime = false

    var body: some View {
        let color = model.calendar.color(for: event)
        let selected = model.selectedEvent?.id == event.id
        HStack(alignment: .top, spacing: 3) {
            RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 3)
            Text((showsTime && !event.isAllDay ? event.start.formatted(.dateTime.hour().minute()) + " " : "") + event.subject)
                .font(.caption2.weight(.medium))
                .strikethrough(event.isCancelled || event.isDeclined)
                .lineLimit(fills ? 3 : 1)
            Spacer(minLength: 0)
        }
        .padding(2)
        .frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil, alignment: .topLeading)
        .frame(height: fills ? nil : 17)
        .background(color.opacity(0.22))
        .background(.background)
        .clipShape(.rect(cornerRadius: 4))
        .overlay { if selected { RoundedRectangle(cornerRadius: 4).strokeBorder(color, lineWidth: 2) } }
        .opacity(event.isDeclined || event.isCancelled || event.end < model.calendar.now ? 0.6 : 1)
        .contentShape(.rect)
        .onTapGesture { model.selectedEvent = event }
        .contextMenu { EventMenu(model: model, event: event) }
        .help("\(event.subject)\n\(Formats.timeRange(event))")
        .accessibilityLabel("\(event.subject), \(Formats.timeRange(event))")
        .accessibilityAddTraits(.isButton)
    }
}
