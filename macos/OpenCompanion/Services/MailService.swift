import Foundation

protocol MailSource: AnyObject {
    func send(_ message: OutgoingMessage) async throws
    /// Saves the message to the Drafts folder in Outlook without sending it.
    func saveDraft(_ message: OutgoingMessage) async throws
    /// The newest messages in the inbox, or the ones matching `search` anywhere in the mailbox.
    func messages(search: String, limit: Int) async throws -> [MailMessage]
    func body(of message: MailMessage) async throws -> MailBody
    func setRead(_ isRead: Bool, message: MailMessage) async throws
    /// Replies with formatted text (`html`) above the quoted original.
    func reply(to message: MailMessage, html: String, all: Bool) async throws
    func forward(_ message: MailMessage, to recipients: [Recipient], comment: String) async throws
    /// Moves the message to Deleted Items. Returns its new id there, for moving it back.
    @discardableResult func delete(_ message: MailMessage) async throws -> String?
    /// Puts a deleted message, by the id `delete` returned, back in the inbox.
    func restore(deletedID: String) async throws
    /// The calendar event a meeting message is about.
    func eventID(for message: MailMessage) async throws -> String?
}

/// Sends mail as the signed-in user through the Outlook REST API.
final class OutlookMailService: MailSource {
    /// Outlook rejects requests over about 4 MB, and attachments grow by a third when encoded.
    static let attachmentLimit = 2_800_000

    private let client: M365Client

    init(client: M365Client) { self.client = client }

    func send(_ message: OutgoingMessage) async throws {
        let body: [String: Any] = ["Message": Self.payload(message), "SaveToSentItems": message.saveToSentItems]
        _ = try await client.json(.outlook, method: "POST", url: "\(client.host)/api/v2.0/me/sendmail", body: body)
    }

    func saveDraft(_ message: OutgoingMessage) async throws {
        _ = try await client.json(.outlook, method: "POST", url: "\(client.host)/api/v2.0/me/messages", body: Self.payload(message))
    }

    private static let listFields = "Subject,From,ToRecipients,CcRecipients,ReceivedDateTime,BodyPreview,IsRead,HasAttachments,Importance,WebLink"

    func messages(search: String, limit: Int) async throws -> [MailMessage] {
        let text = search.trimmingCharacters(in: .whitespaces)
        let url: String
        if text.isEmpty {
            url = "\(client.host)/api/v2.0/me/mailfolders/inbox/messages?$top=\(limit)&$orderby=ReceivedDateTime%20desc&$select=\(Self.listFields)"
        } else {
            // Search can't be combined with sorting; Outlook returns the most relevant first.
            let quoted = M365Client.escape("\"" + text.replacingOccurrences(of: "\"", with: " ") + "\"")
            url = "\(client.host)/api/v2.0/me/messages?$search=\(quoted)&$top=\(limit)&$select=\(Self.listFields)"
        }
        return try await client.json(.outlook, url: url)["value"].array.compactMap(Self.message)
    }

    static func message(_ m: JSON) -> MailMessage? {
        guard let id = m["Id"].string else { return nil }
        func person(_ node: JSON) -> Recipient? {
            node["EmailAddress"]["Address"].string.map { Recipient(name: node["EmailAddress"]["Name"].string ?? "", email: $0) }
        }
        let received = OutlookCalendarService.date(m["ReceivedDateTime"].string, allDay: false) ?? .distantPast
        return MailMessage(
            id: id, subject: m["Subject"].string ?? "(No subject)", from: person(m["From"]),
            to: m["ToRecipients"].array.compactMap(person), cc: m["CcRecipients"].array.compactMap(person),
            received: received, preview: m["BodyPreview"].string ?? "", isRead: m["IsRead"].bool ?? true,
            hasAttachments: m["HasAttachments"].bool ?? false, isImportant: m["Importance"].string == "High",
            isMeetingMessage: (m["@odata.type"].string ?? "").contains("EventMessage"),
            webLink: m["WebLink"].string.flatMap { URL(string: $0) })
    }

    private func path(_ message: MailMessage) -> String { "\(client.host)/api/v2.0/me/messages/\(M365Client.escape(message.id))" }

    func body(of message: MailMessage) async throws -> MailBody {
        let json = try await client.json(.outlook, url: path(message) + "?$select=Body,HasAttachments")
        var names: [String] = []
        if json["HasAttachments"].bool == true, let list = try? await client.json(.outlook, url: path(message) + "/attachments?$select=Name") {
            names = list["value"].array.compactMap { $0["Name"].string }
        }
        let content = json["Body"]["Content"].string ?? ""
        let isHTML = (json["Body"]["ContentType"].string ?? "HTML").uppercased() == "HTML"
        return MailBody(html: isHTML ? content : "<pre style=\"white-space:pre-wrap;font:inherit\">\(HTMLExport.escape(content))</pre>", attachmentNames: names)
    }

    func setRead(_ isRead: Bool, message: MailMessage) async throws {
        _ = try await client.json(.outlook, method: "PATCH", url: path(message), body: ["IsRead": isRead])
    }

    func reply(to message: MailMessage, html: String, all: Bool) async throws {
        // Outlook drafts the reply with the original quoted; the formatted text goes in above it, then it is sent.
        let draft = try await client.json(.outlook, method: "POST", url: path(message) + (all ? "/createreplyall" : "/createreply"))
        guard let draftID = draft["Id"].string else { throw HTTPError(status: 0, message: "Outlook didn't create the reply.") }
        let draftURL = "\(client.host)/api/v2.0/me/messages/\(M365Client.escape(draftID))"
        let body = Self.inserting(html, into: draft["Body"]["Content"].string ?? "")
        _ = try await client.json(.outlook, method: "PATCH", url: draftURL, body: ["Body": ["ContentType": "HTML", "Content": body]])
        _ = try await client.json(.outlook, method: "POST", url: draftURL + "/send")
    }

    /// Puts `html` at the top of a drafted reply, inside its body where it has one.
    static func inserting(_ html: String, into draft: String) -> String {
        if let tag = draft.range(of: #"<body[^>]*>"#, options: [.regularExpression, .caseInsensitive]) {
            return draft.replacingCharacters(in: tag.upperBound..<tag.upperBound, with: html + "<br>")
        }
        return html + "<br>" + draft
    }

    func forward(_ message: MailMessage, to recipients: [Recipient], comment: String) async throws {
        let body: [String: Any] = ["Comment": comment, "ToRecipients": recipients.map { ["EmailAddress": ["Address": $0.email, "Name": $0.label]] }]
        _ = try await client.json(.outlook, method: "POST", url: path(message) + "/forward", body: body)
    }

    @discardableResult func delete(_ message: MailMessage) async throws -> String? {
        // A moved message gets a new id; that is the one to move back.
        try await client.json(.outlook, method: "POST", url: path(message) + "/move", body: ["DestinationId": "DeletedItems"])["Id"].string
    }

    func restore(deletedID: String) async throws {
        let url = "\(client.host)/api/v2.0/me/messages/\(M365Client.escape(deletedID))/move"
        _ = try await client.json(.outlook, method: "POST", url: url, body: ["DestinationId": "Inbox"])
    }

    func eventID(for message: MailMessage) async throws -> String? {
        let url = path(message) + "/Microsoft.OutlookServices.EventMessage/Event?$select=Id"
        return try await client.json(.outlook, url: url)["Id"].string
    }

    static func payload(_ message: OutgoingMessage) -> [String: Any] {
        func addresses(_ list: [Recipient]) -> [[String: Any]] {
            list.map { ["EmailAddress": ["Address": $0.email, "Name": $0.label]] }
        }
        var payload: [String: Any] = [
            "Subject": message.subject,
            "Body": ["ContentType": "HTML", "Content": message.html],
            "ToRecipients": addresses(message.recipients.to),
            "CcRecipients": addresses(message.recipients.cc),
            "BccRecipients": addresses(message.recipients.bcc),
            "Importance": message.importance.rawValue,
            "IsReadReceiptRequested": message.requestReadReceipt,
            "IsDeliveryReceiptRequested": message.requestDeliveryReceipt,
        ]
        if !message.attachments.isEmpty {
            payload["Attachments"] = message.attachments.map {
                ["@odata.type": "#Microsoft.OutlookServices.FileAttachment", "Name": $0.name,
                 "ContentType": $0.contentType, "ContentBytes": $0.data.base64EncodedString()] as [String: Any]
            }
        }
        return payload
    }
}

/// Pretends to send, for `--demo`.
final class DemoMailSource: MailSource {
    private(set) var sent: [OutgoingMessage] = []

    func send(_ message: OutgoingMessage) async throws {
        try? await Task.sleep(for: .milliseconds(400))
        sent.append(message)
    }

    func saveDraft(_ message: OutgoingMessage) async throws {
        try? await Task.sleep(for: .milliseconds(300))
    }

    private lazy var inbox: [MailMessage] = Self.sampleInbox()

    private static func sampleInbox() -> [MailMessage] {
        func mail(_ id: String, _ from: (String, String), _ subject: String, _ preview: String, hoursAgo: Double, _ change: (inout MailMessage) -> Void = { _ in }) -> MailMessage {
            var message = MailMessage(id: id, subject: subject, from: Recipient(name: from.0, email: from.1 + "@example.com"),
                                      to: [Recipient(name: "Jordan Smith", email: "you@example.com")],
                                      received: Date().addingTimeInterval(-hoursAgo * 3600), preview: preview)
            change(&message)
            return message
        }
        return [
            mail("m1", ("Chris Park", "chris"), "Roadmap follow-up", "Thanks for the notes. Two things before Thursday: can you confirm the dates and", hoursAgo: 0.5) { $0.isRead = false },
            mail("m2", ("Sam Rivera", "sam"), "Following up on the roadmap", "When: tomorrow 12:30 PM. Where: Microsoft Teams Meeting", hoursAgo: 2) { $0.isRead = false; $0.isMeetingMessage = true },
            mail("m3", ("Avery Lee", "avery"), "Design review deck", "Attached is the latest deck for the design review. Slides 4 to 9 are new.", hoursAgo: 5) { $0.hasAttachments = true },
            mail("m4", ("Morgan Diaz", "morgan"), "Build is green again", "The flaky test is fixed and the pipeline has been green for six runs.", hoursAgo: 26),
            mail("m5", ("Taylor Brooks", "taylor"), "Quarterly planning: agenda", "Please add your topics to the agenda by end of day Wednesday.", hoursAgo: 30) { $0.isImportant = true },
        ]
    }

    func messages(search: String, limit: Int) async throws -> [MailMessage] {
        let text = search.trimmingCharacters(in: .whitespaces)
        return inbox.filter { text.isEmpty || $0.subject.localizedCaseInsensitiveContains(text) || $0.preview.localizedCaseInsensitiveContains(text) || $0.sender.localizedCaseInsensitiveContains(text) }
    }

    func body(of message: MailMessage) async throws -> MailBody {
        MailBody(html: "<p>Hi Jordan,</p><p>\(HTMLExport.escape(message.preview)) the open questions.</p><ul><li>Dates</li><li>Owners</li></ul><p>Thanks,<br>\(HTMLExport.escape(message.sender))</p>",
                 attachmentNames: message.hasAttachments ? ["Design review.pptx"] : [])
    }

    func setRead(_ isRead: Bool, message: MailMessage) async throws {
        if let index = inbox.firstIndex(where: { $0.id == message.id }) { inbox[index].isRead = isRead }
    }

    func reply(to message: MailMessage, html: String, all: Bool) async throws { try? await Task.sleep(for: .milliseconds(300)) }
    func forward(_ message: MailMessage, to recipients: [Recipient], comment: String) async throws { try? await Task.sleep(for: .milliseconds(300)) }
    private var deleted: [MailMessage] = []

    @discardableResult func delete(_ message: MailMessage) async throws -> String? {
        deleted += inbox.filter { $0.id == message.id }
        inbox.removeAll { $0.id == message.id }
        return message.id
    }

    func restore(deletedID: String) async throws {
        inbox += deleted.filter { $0.id == deletedID }
        inbox.sort { $0.received > $1.received }
        deleted.removeAll { $0.id == deletedID }
    }
    func eventID(for message: MailMessage) async throws -> String? { nil }
}
