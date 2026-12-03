import SwiftUI

/// A colour-coded 24-hour timeline for one day: all-day events on top, overlapping meetings
/// side by side, a now line, and Join buttons on online meetings.
struct DayTimelineView: View {
    @Environment(AppModel.self) private var model
    let day: Date

    private static let hourHeight: CGFloat = 60
    private static let gutter: CGFloat = 58

    @State private var position = ScrollPosition(edge: .top)

    private struct Placed: Identifiable {
        let event: CalendarEvent
        let startMinute: Double
        let endMinute: Double
        let slot: TimelineLayout.Slot
        var id: String { event.id }
    }

    var body: some View {
        let store = model.calendar
        let events = store.events(on: day)
        let allDay = events.filter(\.isDayLong)
        let placed = place(events.filter { !$0.isDayLong })
        let isToday = day.isSameDay(as: store.now)

        VStack(spacing: 0) {
            if !allDay.isEmpty {
                VStack(spacing: 3) {
                    ForEach(allDay) { event in
                        AllDayChip(event: event, isSelected: model.selectedEvent?.id == event.id)
                    }
                }
                .padding(.leading, Self.gutter)
                .padding(.trailing, 10)
                .padding(.vertical, 6)
                Divider()
            }
            ScrollView {
                ZStack(alignment: .topLeading) {
                    hourGrid
                    GeometryReader { geometry in
                        let width = geometry.size.width
                        ForEach(placed) { item in
                            let columnWidth = width / CGFloat(item.slot.columns)
                            let tileWidth = columnWidth * CGFloat(item.slot.span) - 3
                            let height = max(20, (item.endMinute - item.startMinute) / 60 * Self.hourHeight - 2)
                            EventTile(event: item.event, width: tileWidth, height: height,
                                      isSelected: model.selectedEvent?.id == item.event.id)
                                .frame(width: tileWidth, height: height)
                                .offset(x: columnWidth * CGFloat(item.slot.column) + 1,
                                        y: item.startMinute / 60 * Self.hourHeight)
                        }
                    }
                    .padding(.leading, Self.gutter)
                    .padding(.trailing, 10)

                    if isToday {
                        NowLine()
                            .offset(y: wallMinutes(store.now) / 60 * Self.hourHeight - 4)
                            .padding(.leading, Self.gutter - 5)
                    }
                }
                .frame(height: 24 * Self.hourHeight)
                .padding(.vertical, 8)
            }
            .scrollPosition($position)
            .onAppear { scrollToStart(placed, isToday: isToday) }
            .onChange(of: day) { scrollToStart(placed, isToday: isToday) }
            .onChange(of: store.hasLoaded) { scrollToStart(placed, isToday: isToday) }
        }
    }

    /// Puts an hour before now, or the day's first meeting, at the top of the view.
    private func scrollToStart(_ placed: [Placed], isToday: Bool) {
        position.scrollTo(y: scrollTarget(placed, isToday: isToday) * Self.hourHeight)
    }

    private var hourGrid: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { hour in
                HStack(alignment: .top, spacing: 6) {
                    Text(hour == 0 ? "" : hourLabel(hour))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(width: Self.gutter - 10, alignment: .trailing)
                        .offset(y: -6)
                    Rectangle()
                        .fill(.separator)
                        .frame(height: 1)
                }
                .frame(height: Self.hourHeight, alignment: .top)
            }
        }
    }

    private func hourLabel(_ hour: Int) -> String {
        let date = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
        return date.formatted(.dateTime.hour())
    }

    /// Wall-clock minutes into `day`, so the 24 fixed rows stay right on daylight-saving days.
    private func wallMinutes(_ date: Date) -> Double {
        let start = day.startOfDay
        if date <= start { return 0 }
        if date >= start.adding(days: 1) { return 1440 }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return Double((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
    }

    private func place(_ events: [CalendarEvent]) -> [Placed] {
        let minimum = 22 / Self.hourHeight * 60
        let spans = events
            .map { event -> (event: CalendarEvent, start: Double, end: Double) in
                let start = wallMinutes(event.start)
                return (event, start, max(wallMinutes(event.end), start + minimum))
            }
            .sorted { $0.start != $1.start ? $0.start < $1.start : $0.end > $1.end }
        let slots = TimelineLayout.pack(spans.map { (start: $0.start, end: $0.end) })
        return zip(spans, slots).map { Placed(event: $0.event, startMinute: $0.start, endMinute: $0.end, slot: $1) }
    }

    /// The hour to put at the top of the view.
    private func scrollTarget(_ placed: [Placed], isToday: Bool) -> Double {
        let first = placed.first.map { $0.startMinute / 60 } ?? 8
        guard isToday else { return max(0, min(first, 8) - 0.25) }
        // Keep "now" near the top, but never open on an empty evening: show the last meetings instead.
        let now = wallMinutes(model.calendar.now) / 60 - 1
        let lastStart = placed.map { $0.startMinute / 60 }.max().map { $0 - 0.5 } ?? now
        return max(0, min(now, max(lastStart, first - 0.25)))
    }
}

private struct NowLine: View {
    var body: some View {
        HStack(spacing: 0) {
            Circle().fill(.red).frame(width: 9, height: 9)
            Rectangle().fill(.red).frame(height: 1.5)
        }
        .frame(height: 9)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct AllDayChip: View {
    @Environment(AppModel.self) private var model
    let event: CalendarEvent
    let isSelected: Bool

    var body: some View {
        let color = model.calendar.color(for: event)
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 4, height: 14)
            Text(event.subject)
                .font(.callout.weight(.medium))
                .strikethrough(event.isCancelled || event.isDeclined)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(color.opacity(0.18), in: .rect(cornerRadius: 6))
        .overlay { if isSelected { RoundedRectangle(cornerRadius: 6).strokeBorder(color, lineWidth: 2) } }
        .contentShape(.rect)
        .onTapGesture { model.show(event) }
        .contextMenu { EventMenu(model: model, event: event) }
    }
}

private struct EventTile: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    let event: CalendarEvent
    let width: CGFloat
    let height: CGFloat
    let isSelected: Bool

    var body: some View {
        let color = model.calendar.color(for: event)
        let faded = event.end < model.calendar.now || event.isCancelled || event.isDeclined || event.showAs == "Free"
        let showJoin = event.joinURL != nil && !event.isCancelled && height >= 24
        let iconOnly = width < 220
        let shape = RoundedRectangle(cornerRadius: 6)

        HStack(alignment: .top, spacing: 0) {
            Rectangle().fill(color).frame(width: 4)
            VStack(alignment: .leading, spacing: 1) {
                if height < 40 {
                    Text(event.subject).font(.caption.weight(.semibold)).lineLimit(1)
                } else {
                    Text(event.subject)
                        .font(.callout.weight(.semibold))
                        .strikethrough(event.isCancelled || event.isDeclined)
                        .lineLimit(height >= 90 ? 2 : 1)
                    if height >= 56 {
                        Text(Formats.timeRange(event)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    ForEach(event.subtitleParts.prefix(height >= 76 ? 2 : 1), id: \.self) { part in
                        Text(part).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .padding(.leading, 6)
            .padding(.top, height < 30 ? 2 : 5)
            .padding(.trailing, showJoin ? (iconOnly ? 34 : 64) : 4)
            Spacer(minLength: 0)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .background(color.opacity(colorScheme == .dark ? 0.34 : 0.17))
        .background(.background)
        .overlay(alignment: .bottomTrailing) {
            if event.isRecurring, height >= 56, width > 80 {
                Image(systemName: "repeat").font(.caption2).foregroundStyle(.secondary).padding(5)
            }
        }
        .overlay(alignment: .topTrailing) {
            if showJoin {
                JoinButton(event: event, iconOnly: iconOnly)
                    .padding(height < 34 ? 1 : 4)
                    .scaleEffect(height < 30 ? 0.82 : 1, anchor: .topTrailing)
            }
        }
        .clipShape(shape)
        .overlay {
            if isSelected {
                shape.strokeBorder(color, lineWidth: 2)
            } else if event.isTentative {
                shape.strokeBorder(color.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
        .opacity(faded ? 0.6 : 1)
        .contentShape(shape)
        .onTapGesture { model.show(event) }
        .contextMenu { EventMenu(model: model, event: event) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(event.subject), \(Formats.timeRange(event))")
        .accessibilityAddTraits(.isButton)
        .help(event.subject)
    }
}
