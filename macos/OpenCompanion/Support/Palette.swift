import SwiftUI

enum Palette {
    /// Outlook's category colour presets, Preset0 ... Preset24.
    static let presets: [UInt32] = [
        0xC50F1F, 0xA74109, 0xFF8C00, 0xEAA300, 0x13A10E, 0x00B7C3, 0x73AA24, 0x00BCF2, 0x7160E8, 0xE43BA6,
        0x859599, 0x005B70, 0x7A7574, 0x5D5A58, 0x393939, 0x750B1C, 0xDA3B01, 0x4D291C, 0xC19C00, 0x0B6A0B,
        0x006666, 0x498205, 0x003966, 0x401B6C, 0x77004D,
    ]
    static let defaultEvent: UInt32 = 0x0078D4

    private static let avatars: [UInt32] = [
        0xC50F1F, 0xA74109, 0x986F0B, 0x0B6A0B, 0x038387, 0x005B70, 0x0078D4, 0x4F6BED,
        0x5C2E91, 0x8764B8, 0x881798, 0xC239B3, 0x498205, 0x5D5A58,
    ]

    /// `preset` is "Preset7" and the like; anything else gets the default blue.
    static func eventColor(preset: String?) -> Color {
        guard let preset, preset.lowercased().hasPrefix("preset"),
              let index = Int(preset.dropFirst(6)), presets.indices.contains(index) else { return Color(hex: defaultEvent) }
        return Color(hex: presets[index])
    }

    /// A stable colour for someone without a photo.
    static func avatarColor(for seed: String) -> Color {
        var n: UInt32 = 0
        for unit in seed.utf16 { n = n &* 31 &+ UInt32(unit) }
        return Color(hex: avatars[Int(n % UInt32(avatars.count))])
    }
}

extension Presence.Availability {
    var color: Color {
        switch self {
        case .available: Color(hex: 0x13A10E)
        case .busy, .doNotDisturb: Color(hex: 0xC50F1F)
        case .beRightBack, .away: Color(hex: 0xEAA300)
        case .offline, .unknown: Color.gray
        }
    }
    var symbol: String {
        switch self {
        case .available: "checkmark.circle.fill"
        case .busy: "circle.fill"
        case .doNotDisturb: "minus.circle.fill"
        case .beRightBack, .away: "clock.fill"
        case .offline, .unknown: "circle"
        }
    }
}

extension BusyStatus {
    /// The colour used for this status in free/busy grids and strips.
    var color: Color {
        switch self {
        case .free: Color.green.opacity(0.22)
        case .elsewhere: Color.teal.opacity(0.45)
        case .tentative: Color.orange.opacity(0.6)
        case .busy: Color(hex: 0x0078D4).opacity(0.85)
        case .outOfOffice: Color.purple.opacity(0.8)
        case .unknown: Color.gray.opacity(0.18)
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

extension Date {
    var startOfDay: Date { Calendar.current.startOfDay(for: self) }

    func adding(days: Int) -> Date { Calendar.current.date(byAdding: .day, value: days, to: self) ?? self }

    func isSameDay(as other: Date) -> Bool { Calendar.current.isDate(self, inSameDayAs: other) }

    /// The first day of this date's week, following the user's locale.
    var startOfWeek: Date { Calendar.current.dateInterval(of: .weekOfYear, for: self)?.start ?? startOfDay }

    var shortTime: String { formatted(date: .omitted, time: .shortened) }
}

enum Formats {
    /// "9:00 – 10:00 AM" style range, or "All day".
    static func timeRange(_ event: CalendarEvent) -> String {
        if event.isAllDay { return "All day" }
        return (event.start..<event.end).formatted(.interval.hour().minute())
    }

    static func duration(_ interval: TimeInterval) -> String {
        let minutes = max(1, Int((interval / 60).rounded()))
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "\(hours) hr" : "\(hours) hr \(rest) min"
    }
}
