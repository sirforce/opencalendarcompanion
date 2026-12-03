import SwiftUI
import WebKit

/// The middle column in mail mode: the inbox, search results, or just the invitations.
struct MailListColumn: View {
    @Environment(AppModel.self) private var model
    let invitationsOnly: Bool

    var body: some View {
        let store = model.mail
        let messages = invitationsOnly ? store.invitations : store.messages
        Group {
            if !store.hasLoadedMessages {
                if let error = store.messagesError {
                    LoadFailureView(title: "Couldn't Load Mail", message: error) { Task { await store.loadMessages() } }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if messages.isEmpty {
                ContentUnavailableView(invitationsOnly ? "No Invitations in Your Inbox" : store.query.isEmpty ? "Inbox Is Empty" : "No Mail Found",
                                       systemImage: invitationsOnly ? "calendar.badge.checkmark" : "tray")
            } else {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(messages) { message in
                            MailRow(model: model, message: message, isSelected: store.selectedMessageID == message.id)
                        }
                    }
                    .padding(8)
                }
            }
        }
        .task(id: model.calendar.revision) { await store.loadMessages() }
    }
}

private struct MailRow: View {
    let model: AppModel
    let message: MailMessage
    let isSelected: Bool

    var body: some View {
        Button {
            model.mail.selectedMessageID = message.id
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 8, height: 8)
                    .opacity(message.isRead ? 0 : 1)
                    .padding(.top, 5)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(message.sender)
                            .fontWeight(message.isRead ? .regular : .semibold)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if message.isImportant { Image(systemName: "exclamationmark").foregroundStyle(.red).font(.caption) }
                        if message.isMeetingMessage { Image(systemName: "calendar").foregroundStyle(.secondary).font(.caption) }
                        if message.hasAttachments { Image(systemName: "paperclip").foregroundStyle(.secondary).font(.caption) }
                        Text(Self.when(message.received))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(message.subject)
                        .font(.callout.weight(message.isRead ? .regular : .medium))
                        .lineLimit(1)
                    Text(message.preview)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 8)
            .background(isSelected ? AnyShapeStyle(.selection) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(message.isRead ? "Mark as Unread" : "Mark as Read") { Task { await model.mail.setRead(!message.isRead, message) } }
            Button("Forward…") { model.forwardingMail = message }
            if let sender = message.from {
                Button("Show Sender") { model.show(Person(name: sender.label, email: sender.email)) }
            }
            Divider()
            Button("Delete", role: .destructive) { model.deleteMail(message) }
        }
    }

    /// The time for today's mail, the weekday for this week's, otherwise the date.
    static func when(_ date: Date) -> String {
        if date.isSameDay(as: Date()) { return date.shortTime }
        if date > Date().adding(days: -6) { return date.formatted(.dateTime.weekday(.abbreviated)) }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}

/// One message: who it's from and to, its body, and replying to it.
struct MailReadingView: View {
    @Environment(AppModel.self) private var model
    let message: MailMessage

    @State private var content: MailBody?
    @State private var loadError: String?
    @State private var loadsImages = false
    @State private var replyEditor = RichTextController()
    @State private var isSending = false
    @State private var sendError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(16)
            Divider()
            if let content {
                HTMLMessageView(html: content.html, loadsRemoteImages: loadsImages)
            } else if let loadError {
                LoadFailureView(title: "Couldn't Load the Message", message: loadError) { Task { await load() } }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            replyBox
                .padding(12)
        }
        .task(id: message.id) { await load() }
    }

    private func load() async {
        loadError = nil
        content = nil
        do {
            content = try await model.mail.body(of: message)
            await model.mail.setRead(true, message)
        } catch is CancellationError {
        } catch {
            loadError = error.localizedDescription
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message.subject)
                .font(.title3.weight(.bold))
                .textSelection(.enabled)
            HStack(alignment: .top, spacing: 10) {
                AvatarView(person: Person(name: message.sender, email: message.from?.email), size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(message.sender).fontWeight(.medium)
                    if let address = message.from?.email, address.caseInsensitiveCompare(message.sender) != .orderedSame {
                        Text(address).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    if !message.to.isEmpty {
                        Text("To: " + Self.names(message.to) + (message.cc.isEmpty ? "" : "   Cc: " + Self.names(message.cc)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                Spacer()
                Text(message.received.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let names = content?.attachmentNames, !names.isEmpty {
                HStack(spacing: 6) {
                    ForEach(names, id: \.self) { name in
                        Label(name, systemImage: "paperclip")
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.quaternary, in: .capsule)
                    }
                }
                .help("Open the message in Outlook to download attachments")
            }
            if message.isMeetingMessage { InvitationBar(model: model, message: message) }
            HStack(spacing: 8) {
                Button("Forward…", systemImage: "arrowshape.turn.up.right") { model.forwardingMail = message }
                Button("New Message to Sender", systemImage: "square.and.pencil") {
                    model.compose(toAddress: message.from?.email, name: message.sender, subject: "Re: " + message.subject)
                }
                .labelStyle(.iconOnly)
                .help("Write a new message to the sender")
                Button("Mark as Unread", systemImage: "envelope.badge") { Task { await model.mail.setRead(false, message) } }
                    .labelStyle(.iconOnly)
                    .help("Mark as unread")
                Button("Delete", systemImage: "trash", role: .destructive) { model.deleteMail(message) }
                    .labelStyle(.iconOnly)
                    .help("Move to Deleted Items")
                Spacer()
                Toggle("Load pictures", isOn: $loadsImages)
                    .toggleStyle(.checkbox)
                    .help("Pictures stored on the web are not loaded until you ask, so senders can't tell you opened the message")
                if let link = message.webLink {
                    Button("Open in Outlook", systemImage: "arrow.up.forward.app") { Launcher.open(link) }
                        .labelStyle(.iconOnly)
                        .help("Open in Outlook on the web")
                }
            }
        }
    }

    private var replyBox: some View {
        VStack(alignment: .leading, spacing: 4) {
            FormattingBar(controller: replyEditor)
                .padding(.horizontal, -8)
            RichTextEditor(controller: replyEditor)
                .frame(height: 90)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
                .overlay(alignment: .topLeading) {
                    if replyEditor.isEmpty {
                        Text("Reply to \(message.sender)…").foregroundStyle(.tertiary).padding(.horizontal, 19).padding(.vertical, 12).allowsHitTesting(false)
                    }
                }
            HStack {
                if let sendError {
                    Label(sendError, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.callout).lineLimit(2)
                } else {
                    Text("The original message is quoted below your reply.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if isSending { ProgressView().controlSize(.small) }
                Button("Reply All") { send(all: true) }
                    .disabled(message.to.count + message.cc.count < 2)
                Button("Reply") { send(all: false) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
            }
            .disabled(isSending || replyEditor.isEmpty)
        }
    }

    private func send(all: Bool) {
        isSending = true
        sendError = nil
        Task {
            do {
                try await model.mail.reply(to: message, html: replyEditor.html, all: all)
                replyEditor.setPlainText("")
                model.notice = all ? "Replied to everyone." : "Replied to \(message.sender)."
            } catch {
                sendError = "Couldn't send the reply. \(error.localizedDescription)"
            }
            isSending = false
        }
    }

    private static func names(_ people: [Recipient]) -> String {
        let shown = people.prefix(4).map(\.label).joined(separator: "; ")
        return people.count > 4 ? "\(shown) and \(people.count - 4) more" : shown
    }
}

/// Accept, Tentative and Decline for a meeting invitation that arrived by mail.
private struct InvitationBar: View {
    let model: AppModel
    let message: MailMessage
    @State private var working = false

    var body: some View {
        HStack(spacing: 8) {
            Label("Meeting invitation", systemImage: "calendar").foregroundStyle(.secondary)
            ForEach(MeetingResponse.allCases) { option in
                Button(option.title, systemImage: option.symbol) { respond(option) }
            }
            if working { ProgressView().controlSize(.small) }
            Spacer()
        }
        .disabled(working)
        .padding(8)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
    }

    private func respond(_ option: MeetingResponse) {
        working = true
        Task {
            defer { working = false }
            guard let id = await model.mail.eventID(for: message) else {
                model.actionError = "Couldn't find the meeting for this invitation. It may have been cancelled or already removed."
                return
            }
            let event = CalendarEvent(id: id, subject: message.subject, start: Date(), end: Date())
            let notify = UserDefaults.standard.object(forKey: "notifyOrganizerOnResponse") as? Bool ?? true
            do {
                try await model.calendar.respond(to: event, with: option, notifyOrganizer: notify)
                model.notice = "\(option.status == "TentativelyAccepted" ? "Tentatively accepted" : option.status) “\(message.subject)”."
                await model.mail.loadMessages()
            } catch {
                model.actionError = "Couldn't send your response. \(error.localizedDescription)"
            }
        }
    }
}

/// Shows a message body. Scripts never run, and nothing is fetched from the web unless
/// `loadsRemoteImages` is on, so opening a message doesn't tell its sender.
struct HTMLMessageView: NSViewRepresentable {
    let html: String
    let loadsRemoteImages: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.setAccessibilityLabel("Message body")
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        let page = Self.page(html, loadsRemoteImages: loadsRemoteImages)
        guard context.coordinator.loaded != page else { return }
        context.coordinator.loaded = page
        view.loadHTMLString(page, baseURL: nil)
    }

    /// Wraps a message in a page whose policy forbids scripts and, unless allowed, web content.
    static func page(_ html: String, loadsRemoteImages: Bool) -> String {
        let images = loadsRemoteImages ? "data: cid: https:" : "data: cid:"
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src \(images); font-src data:">
        <style>html{color-scheme:light}body{font:13px -apple-system,Helvetica,Arial,sans-serif;color:#1d1d1f;background:#fff;margin:14px;overflow-wrap:anywhere}img{max-width:100%;height:auto}</style>
        </head><body>\(html)</body></html>
        """
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var loaded = ""

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            // Links open in the browser; the view itself only ever shows the message.
            guard action.navigationType == .linkActivated else { return .allow }
            Launcher.open(action.request.url)
            return .cancel
        }
    }
}
