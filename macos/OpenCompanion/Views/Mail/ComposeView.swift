import SwiftUI
import UniformTypeIdentifiers

/// A new message: recipients with a people picker, subject, priority and receipts,
/// attachments and a rich text body. Sent from your Microsoft 365 mailbox.
struct ComposeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let seed: ComposeSeed

    @State private var recipients: RecipientSet
    @State private var subject: String
    @State private var showCc: Bool
    @State private var showBcc: Bool
    @State private var importance = MailImportance.normal
    @State private var readReceipt = false
    @State private var deliveryReceipt = false
    @State private var saveToSent = true
    @State private var attachments: [MailAttachment] = []
    @State private var controller = RichTextController()

    @State private var isWorking = false
    @State private var error: String?
    @State private var notice: String?
    @State private var pickingFiles = false
    @State private var namingList = false
    @State private var listName = ""
    @State private var confirmingEmptySubject = false
    @State private var confirmingDiscard = false
    /// Set once the message is sent or deliberately discarded, so the window may close.
    @State private var mayClose = false

    init(seed: ComposeSeed) {
        self.seed = seed
        _recipients = State(initialValue: seed.recipients)
        _subject = State(initialValue: seed.subject)
        _showCc = State(initialValue: !seed.recipients.cc.isEmpty)
        _showBcc = State(initialValue: !seed.recipients.bcc.isEmpty)
    }

    private var taken: Set<String> { Set(recipients.all.map(\.id)) }
    /// Whether closing now would lose something: anyone addressed, a subject, attachments, or
    /// body text beyond the signature a new message starts with.
    private var hasUnsavedWork: Bool {
        if mayClose { return false }
        let body = controller.attributedText.string.trimmingCharacters(in: .whitespacesAndNewlines)
        return recipients != seed.recipients || subject != seed.subject || !attachments.isEmpty
            || (controller.textView != nil && body != (seed.body + Self.initialBody).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var attachmentBytes: Int { attachments.reduce(0) { $0 + $1.data.count } }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(alignment: .top) {
                    RecipientField(label: "To:", recipients: $recipients.to, taken: taken)
                    HStack(spacing: 10) {
                        if !showCc { Button("Cc") { showCc = true } }
                        if !showBcc { Button("Bcc") { showBcc = true } }
                    }
                    .buttonStyle(.link)
                    .padding(.top, 7)
                }
                if showCc {
                    Divider()
                    RecipientField(label: "Cc:", recipients: $recipients.cc, taken: taken)
                }
                if showBcc {
                    Divider()
                    RecipientField(label: "Bcc:", recipients: $recipients.bcc, taken: taken)
                }
                Divider()
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Subject:")
                        .foregroundStyle(.secondary)
                        .frame(width: 54, alignment: .trailing)
                    TextField("", text: $subject)
                        .textFieldStyle(.plain)
                        .accessibilityLabel("Subject")
                    if importance != .normal {
                        Label(importance.title, systemImage: importance.symbol)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(importance == .high ? .red : .secondary)
                    }
                }
                .padding(.vertical, 7)
            }
            .padding(.horizontal, 14)
            .padding(.top, 4)

            Divider()
            FormattingBar(controller: controller)
            Divider()
            RichTextEditor(controller: controller, initialText: seed.body + Self.initialBody)
                .frame(minHeight: 180)

            if !attachments.isEmpty { attachmentBar }
            if let error {
                banner(error, symbol: "exclamationmark.triangle.fill", tint: .red)
            } else if let notice {
                banner(notice, symbol: "checkmark.circle.fill", tint: .green)
            }
        }
        .frame(minWidth: 560, minHeight: 440)
        .recipientDropdownHost()
        .background(CloseGuard(shouldAsk: hasUnsavedWork) { confirmingDiscard = true })
        .confirmationDialog("Discard this message?", isPresented: $confirmingDiscard) {
            Button("Discard Message", role: .destructive) {
                mayClose = true
                dismiss()
            }
            Button("Save Draft to Outlook") { saveDraft(thenClose: true) }
            Button("Keep Writing", role: .cancel) {}
        } message: {
            Text("It hasn't been sent or saved.")
        }
        .navigationTitle(subject.isEmpty ? "New Message" : subject)
        .toolbar { toolbar }
        .disabled(isWorking)
        .fileImporter(isPresented: $pickingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true, onCompletion: attach)
        .alert("Save Recipients as a List", isPresented: $namingList) {
            TextField("List name", text: $listName)
            Button("Save") { model.mail.saveList(named: listName, recipients: recipients) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Pick this list from the Recipients menu to address a future message to the same people.")
        }
        .confirmationDialog("Send this message without a subject?", isPresented: $confirmingEmptySubject) {
            Button("Send Anyway") { send(checkSubject: false) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private static var initialBody: String {
        let signature = (UserDefaults.standard.string(forKey: MailStore.signatureKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return signature.isEmpty ? "" : "\n\n\(signature)"
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button {
                send(checkSubject: true)
            } label: {
                if isWorking {
                    ProgressView().controlSize(.small)
                } else {
                    Label("Send", systemImage: "paperplane.fill").labelStyle(.titleAndIcon)
                }
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.return, modifiers: .command)
            .help("Send (⌘↩)")
        }
        ToolbarItemGroup {
            Button("Attach", systemImage: "paperclip") { pickingFiles = true }
                .help("Attach files")
            Menu("Priority", systemImage: importance == .high ? "exclamationmark.circle.fill" : "exclamationmark.circle") {
                Picker("Priority", selection: $importance) {
                    ForEach(MailImportance.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
                .pickerStyle(.inline)
            }
            .help("Priority")
            Menu("Options", systemImage: "slider.horizontal.3") {
                Toggle("Request a Read Receipt", isOn: $readReceipt)
                Toggle("Request a Delivery Receipt", isOn: $deliveryReceipt)
                Divider()
                Toggle("Save a Copy in Sent Items", isOn: $saveToSent)
            }
            .help("Receipts and sent items")
            recipientsMenu
            Button("Save Draft", systemImage: "tray.and.arrow.down") { saveDraft() }
                .help("Save to Drafts in Outlook")
        }
    }

    private var recipientsMenu: some View {
        Menu("Recipients", systemImage: "person.2.badge.gearshape") {
            if let last = model.mail.lastRecipients {
                Button("Use Last Message's Recipients") { recipients.merge(last); revealLines() }
                Text(last.summary)
                Divider()
            }
            if model.mail.lists.isEmpty {
                Text("No Saved Lists")
            } else {
                Section("Saved Lists") {
                    ForEach(model.mail.lists) { list in
                        Button("\(list.name) (\(list.recipients.all.count))") { recipients.merge(list.recipients); revealLines() }
                    }
                }
            }
            Divider()
            Button("Save Current Recipients as a List…") {
                listName = ""
                namingList = true
            }
            .disabled(recipients.isEmpty)
            if !model.mail.lists.isEmpty {
                Menu("Delete List") {
                    ForEach(model.mail.lists) { list in
                        Button(list.name, role: .destructive) { model.mail.deleteList(list) }
                    }
                }
            }
            Button("Clear All Recipients") { recipients = RecipientSet() }
                .disabled(recipients.isEmpty)
        }
        .help("Reuse or save recipients")
    }

    private func revealLines() {
        if !recipients.cc.isEmpty { showCc = true }
        if !recipients.bcc.isEmpty { showBcc = true }
    }

    // MARK: Attachments and banners

    private var attachmentBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(attachments) { file in
                    HStack(spacing: 5) {
                        Image(systemName: "doc")
                        Text(file.name).lineLimit(1)
                        Text(file.data.count.formatted(.byteCount(style: .file))).foregroundStyle(.secondary)
                        Button("Remove \(file.name)", systemImage: "xmark") { attachments.removeAll { $0.id == file.id } }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.plain)
                            .font(.caption2.weight(.bold))
                    }
                    .font(.callout)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(.quaternary, in: .capsule)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .scrollIndicators(.hidden)
    }

    private func banner(_ text: String, symbol: String, tint: Color) -> some View {
        Label(text, systemImage: symbol)
            .foregroundStyle(tint)
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.bar)
    }

    private func attach(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result else { return }
        error = nil
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                error = "Couldn't read \(url.lastPathComponent)."
                continue
            }
            guard attachmentBytes + data.count <= OutlookMailService.attachmentLimit else {
                error = "Attachments can total \(OutlookMailService.attachmentLimit.formatted(.byteCount(style: .file))) here. Use Outlook for larger files."
                continue
            }
            let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            attachments.append(MailAttachment(name: url.lastPathComponent, contentType: type, data: data))
        }
    }

    // MARK: Sending

    private func message() -> OutgoingMessage {
        OutgoingMessage(recipients: recipients, subject: subject.trimmingCharacters(in: .whitespaces), html: controller.html,
                        importance: importance, requestReadReceipt: readReceipt, requestDeliveryReceipt: deliveryReceipt,
                        saveToSentItems: saveToSent, attachments: attachments)
    }

    /// Ends editing in the address fields so an address that was typed but not confirmed is added.
    private func finishEditing() async {
        NSApp.keyWindow?.makeFirstResponder(nil)
        try? await Task.sleep(for: .milliseconds(60))
    }

    private func send(checkSubject: Bool) {
        Task {
            await finishEditing()
            error = nil
            notice = nil
            guard !recipients.isEmpty else {
                error = "Add at least one recipient."
                return
            }
            if checkSubject, subject.trimmingCharacters(in: .whitespaces).isEmpty {
                confirmingEmptySubject = true
                return
            }
            isWorking = true
            defer { isWorking = false }
            do {
                try await model.mail.send(message())
                mayClose = true
                dismiss()
            } catch {
                self.error = "Couldn't send the message. \(error.localizedDescription)"
            }
        }
    }

    private func saveDraft(thenClose: Bool = false) {
        Task {
            await finishEditing()
            error = nil
            notice = nil
            isWorking = true
            defer { isWorking = false }
            do {
                try await model.mail.saveDraft(message())
                notice = "Saved to Drafts in Outlook."
                if thenClose {
                    mayClose = true
                    dismiss()
                }
            } catch {
                self.error = "Couldn't save the draft. \(error.localizedDescription)"
            }
        }
    }
}
