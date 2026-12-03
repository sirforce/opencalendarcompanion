import SwiftUI
import WidgetKit

struct ScheduleEntry: TimelineEntry {
    let date: Date
    let events: [WidgetEvent]
    /// False when the app hasn't shared a schedule (not opened yet, or not signed for sharing).
    let hasData: Bool
}

struct ScheduleProvider: TimelineProvider {
    func placeholder(in context: Context) -> ScheduleEntry { Self.sample }

    func getSnapshot(in context: Context, completion: @escaping (ScheduleEntry) -> Void) {
        completion(context.isPreview ? Self.sample : entry(at: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ScheduleEntry>) -> Void) {
        let now = Date()
        let events = SharedSchedule.read()?.events ?? []
        // A fresh view now, and again whenever a meeting starts or ends, so "now" and "next" stay right.
        let moments = Set(events.flatMap { [$0.start, $0.end] }.filter { $0 > now && $0 < now.addingTimeInterval(12 * 3600) })
        let dates = [now] + moments.sorted().prefix(24)
        let refresh = now.addingTimeInterval(30 * 60)
        completion(Timeline(entries: dates.map(entry), policy: .after(refresh)))
    }

    private func entry(at date: Date) -> ScheduleEntry {
        let snapshot = SharedSchedule.read()
        return ScheduleEntry(date: date, events: snapshot?.events ?? [], hasData: snapshot != nil)
    }

    static var sample: ScheduleEntry {
        let now = Date()
        func event(_ subject: String, _ minutes: Double, _ length: Double, _ color: UInt32, _ place: String) -> WidgetEvent {
            WidgetEvent(id: subject, subject: subject, start: now.addingTimeInterval(minutes * 60), end: now.addingTimeInterval((minutes + length) * 60),
                        location: place, joinURL: URL(string: "https://teams.microsoft.com/l/meetup-join/sample"), color: color)
        }
        return ScheduleEntry(date: now, events: [event("Team standup", 10, 30, 0x498205, "Microsoft Teams Meeting"),
                                                 event("Design review", 60, 60, 0x0B6A0B, "Zoom"),
                                                 event("1:1", 180, 45, 0x7160E8, "Microsoft Teams Meeting")], hasData: true)
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

private struct NoDataView: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "calendar").font(.title2).foregroundStyle(.secondary)
            Text("Open Open Companion to load your calendar.")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
    }
}

/// The meeting that is on now or next today.
struct NextMeetingView: View {
    let entry: ScheduleEntry

    var body: some View {
        if !entry.hasData {
            NoDataView()
        } else if let event = SharedSchedule.next(in: entry.events, at: entry.date) {
            let started = event.start <= entry.date
            VStack(alignment: .leading, spacing: 4) {
                Text(started ? "Now" : "Up next")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(started ? Color.red : .secondary)
                Text(event.subject)
                    .font(.headline)
                    .lineLimit(3)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                // Counts down (or up) by itself between refreshes.
                Text(started ? event.end : event.start, style: .relative)
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Color(hex: event.color))
                Text((started ? "left · ends " : "at ") + (started ? event.end : event.start).formatted(date: .omitted, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            VStack(spacing: 6) {
                Image(systemName: "checkmark.circle").font(.title2).foregroundStyle(.green)
                Text("Nothing else today").font(.callout)
            }
        }
    }
}

/// What is left of today, with Join links.
struct AgendaView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ScheduleEntry

    var body: some View {
        if !entry.hasData {
            NoDataView()
        } else {
            let events = SharedSchedule.remaining(in: entry.events, on: entry.date)
            let limit = family == .systemLarge ? 7 : 3
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(entry.date.formatted(.dateTime.weekday(.wide).month().day()))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if events.count > limit { Text("+\(events.count - limit) more").font(.caption2).foregroundStyle(.secondary) }
                }
                if events.isEmpty {
                    Spacer()
                    Text("Nothing else today").frame(maxWidth: .infinity)
                    Spacer()
                } else {
                    ForEach(events.prefix(limit)) { event in
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 2).fill(Color(hex: event.color)).frame(width: 4)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(event.subject).font(.callout.weight(.medium)).lineLimit(1)
                                Text(event.isAllDay ? "All day" : (event.start..<event.end).formatted(.interval.hour().minute()))
                                    .font(.caption)
                                    .foregroundStyle(event.start <= entry.date && !event.isAllDay ? Color.red : .secondary)
                            }
                            Spacer(minLength: 4)
                            if let url = event.joinURL {
                                Link(destination: url) {
                                    Label("Join", systemImage: "video.fill")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Color.accentColor, in: .capsule)
                                        .foregroundStyle(.white)
                                }
                            }
                        }
                        .frame(height: 30)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

struct NextMeetingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NextMeeting", provider: ScheduleProvider()) { entry in
            NextMeetingView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Next Meeting")
        .description("The meeting that is on now or next today, with a countdown.")
        .supportedFamilies([.systemSmall])
    }
}

struct AgendaWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Agenda", provider: ScheduleProvider()) { entry in
            AgendaView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Today")
        .description("What's left of today, with Join buttons.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

@main
struct OpenCompanionWidgets: WidgetBundle {
    var body: some Widget {
        NextMeetingWidget()
        AgendaWidget()
    }
}
