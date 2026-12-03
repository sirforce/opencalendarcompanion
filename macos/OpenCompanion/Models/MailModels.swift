import Foundation

struct Recipient: Identifiable, Hashable, Codable {
    var name: String
    var email: String

    var id: String { email.lowercased() }
    /// The name, unless all we know is the address.
    var label: String { name.isEmpty ? email : name }

    init(name: String = "", email: String) {
        self.name = name.caseInsensitiveCompare(email) == .orderedSame ? "" : name
        self.email = email
    }

    init?(_ person: Person) {
        guard let email = person.email, Recipient.isValid(email) else { return nil }
        self.init(name: person.name, email: email)
    }

    static func isValid(_ email: String) -> Bool {
        email.wholeMatch(of: #/[^@\s<>,;"]+@[^@\s<>,;"]+\.[^@\s<>,;"]+/#) != nil
    }

    /// Reads "someone@example.com" or "Some One <someone@example.com>".
    static func parse(_ text: String) -> Recipient? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let match = trimmed.wholeMatch(of: #/(.*)<\s*([^<>\s]+)\s*>/#) {
            let email = String(match.2)
            guard isValid(email) else { return nil }
            let name = match.1.trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            return Recipient(name: name, email: email)
        }
        return isValid(trimmed) ? Recipient(email: trimmed) : nil
    }
}

/// The To, Cc and Bcc lines of a message.
struct RecipientSet: Hashable, Codable {
    var to: [Recipient] = []
    var cc: [Recipient] = []
    var bcc: [Recipient] = []

    var isEmpty: Bool { to.isEmpty && cc.isEmpty && bcc.isEmpty }
    var all: [Recipient] { to + cc + bcc }
    var summary: String {
        let names = all.map(\.label)
        return names.count <= 3 ? names.joined(separator: ", ") : names.prefix(3).joined(separator: ", ") + " +\(names.count - 3)"
    }

    /// Adds another set's people, skipping anyone already on any line.
    mutating func merge(_ other: RecipientSet) {
        var seen = Set(all.map(\.id))
        to += other.to.filter { seen.insert($0.id).inserted }
        cc += other.cc.filter { seen.insert($0.id).inserted }
        bcc += other.bcc.filter { seen.insert($0.id).inserted }
    }
}

/// A named group of recipients saved for reuse.
struct RecipientList: Identifiable, Hashable, Codable {
    var id = UUID()
    var name: String
    var recipients: RecipientSet
}

enum MailImportance: String, CaseIterable, Identifiable {
    case low = "Low", normal = "Normal", high = "High"

    var id: String { rawValue }
    var title: String { self == .normal ? "Normal Priority" : "\(rawValue) Priority" }
    var symbol: String {
        switch self {
        case .low: "arrow.down"
        case .normal: "minus"
        case .high: "exclamationmark"
        }
    }
}

struct MailAttachment: Identifiable, Hashable {
    let id = UUID()
    var name: String
    var contentType: String
    var data: Data
}

struct OutgoingMessage {
    var recipients = RecipientSet()
    var subject = ""
    var html = ""
    var importance = MailImportance.normal
    var requestReadReceipt = false
    var requestDeliveryReceipt = false
    var saveToSentItems = true
    var attachments: [MailAttachment] = []
}

/// What a new message window starts with.
struct ComposeSeed: Hashable, Codable {
    var id = UUID()
    var recipients = RecipientSet()
    var subject = ""
    /// Text the message starts with, above the signature.
    var body = ""
}

/// A message in your mailbox, as shown in a list.
struct MailMessage: Identifiable, Hashable {
    var id: String
    var subject: String
    var from: Recipient?
    var to: [Recipient] = []
    var cc: [Recipient] = []
    var received: Date
    var preview = ""
    var isRead = true
    var hasAttachments = false
    var isImportant = false
    /// A meeting invitation, update or cancellation rather than ordinary mail.
    var isMeetingMessage = false
    var webLink: URL?

    var sender: String { from?.label ?? "(No sender)" }
}

/// The parts of a message loaded when you open it.
struct MailBody {
    var html: String
    var attachmentNames: [String] = []
}
