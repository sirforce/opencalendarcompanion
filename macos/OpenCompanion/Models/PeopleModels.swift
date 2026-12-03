import Foundation

struct Person: Identifiable, Hashable, Codable {
    /// Directory object id, when known.
    var directoryID: String?
    var name: String
    var email: String?
    var upn: String?
    var title: String?
    var department: String?
    var office: String?
    var company: String?
    var place: String?
    var phones: [String] = []

    /// What Microsoft Graph can look this person up by: object id, sign-in name or email.
    var key: String? { directoryID ?? upn ?? email }
    var id: String { (key ?? name).lowercased() }

    var subtitle: String {
        let parts = [title, department].compactMap { $0 }
        return parts.isEmpty ? (email ?? "") : parts.joined(separator: " · ")
    }

    var initials: String {
        // Drop "(Contractor)" / "[EXT]" style suffixes before picking letters.
        let cleaned = name.replacing(#/\(.*?\)|\[.*?\]/#, with: "")
        let words = cleaned.split(whereSeparator: \.isWhitespace)
        let first = words.first?.first.map(String.init) ?? ""
        let last = words.count > 1 ? (words.last?.first.map(String.init) ?? "") : ""
        let result = (first + last).uppercased()
        return result.isEmpty ? "?" : result
    }

    /// Fills in whatever `other` knows that this value doesn't, preferring `other`'s details.
    func merging(_ other: Person) -> Person {
        var p = self
        p.directoryID = other.directoryID ?? directoryID
        p.name = other.name
        p.email = other.email ?? email
        p.upn = other.upn ?? upn
        p.title = other.title ?? title
        p.department = other.department ?? department
        p.office = other.office ?? office
        p.company = other.company ?? company
        p.place = other.place ?? place
        if !other.phones.isEmpty { p.phones = other.phones }
        return p
    }
}

/// Someone's place in the org: their managers (top of the org first), peers and direct reports.
struct OrgView {
    var person: Person
    var managers: [Person]
    var peers: [Person]
    var reports: [Person]
}

/// Someone's Teams status.
struct Presence: Equatable {
    enum Availability: String {
        case available, busy, doNotDisturb, beRightBack, away, offline, unknown

        /// Reads the service's names ("Available", "BusyIdle", "DoNotDisturb"...).
        init(_ text: String?) {
            switch (text ?? "").lowercased() {
            case "available", "availableidle": self = .available
            case "busy", "busyidle": self = .busy
            case "donotdisturb": self = .doNotDisturb
            case "berightback": self = .beRightBack
            case "away": self = .away
            case "offline": self = .offline
            default: self = .unknown
            }
        }
    }

    var availability: Availability
    /// What they are doing, such as "InAMeeting", when the service says.
    var activity: String?

    /// "In a meeting", "Available", "Do not disturb"...
    var title: String {
        let detail: [String: String] = ["inacall": "In a call", "inameeting": "In a meeting", "inaconferencecall": "In a call",
                                        "presenting": "Presenting", "focusing": "Focusing", "outofoffice": "Out of office"]
        if let known = detail[(activity ?? "").lowercased()] { return known }
        switch availability {
        case .available: return "Available"
        case .busy: return "Busy"
        case .doNotDisturb: return "Do not disturb"
        case .beRightBack: return "Be right back"
        case .away: return "Away"
        case .offline: return "Offline"
        case .unknown: return "Status unknown"
        }
    }
}
