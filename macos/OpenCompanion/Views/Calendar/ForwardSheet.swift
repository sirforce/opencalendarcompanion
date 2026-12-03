import SwiftUI

/// Sends a copy of a meeting invitation or a message to more people.
struct ForwardSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let title: String
    let subject: String
    let detail: String
    let note: String
    let send: ([Recipient], String) async throws -> Void

    /// Forwarding a meeting invitation.
    init(event: CalendarEvent, model: AppModel) {
        title = "Forward Invitation"
        subject = event.subject
        detail = event.start.formatted(.dateTime.weekday(.wide).month().day()) + ", " + Formats.timeRange(event)
        note = "They receive the invitation and can accept it. The organizer is told it was forwarded."
        send = { recipients, comment in
            try await model.calendar.forward(event, to: recipients, comment: comment)
            if model.mail.remembersRecipients { model.mail.remember(RecipientSet(to: recipients)) }
        }
    }

    /// Forwarding a mail message.
    init(message: MailMessage, model: AppModel) {
        title = "Forward Message"
        subject = message.subject
        detail = "From \(message.sender), \(message.received.formatted(date: .abbreviated, time: .shortened))"
        note = "The original message and its attachments are included below your note."
        send = { recipients, comment in try await model.mail.forward(message, to: recipients, comment: comment) }
    }

    @State private var recipients: [Recipient] = []
    @State private var message = ""
    @State private var isWorking = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.title2.weight(.bold))
                Text(subject).lineLimit(2)
                Text(detail).foregroundStyle(.secondary)
            }
            RecipientField(label: "To:", recipients: $recipients, taken: Set(recipients.map(\.id)), labelWidth: 30)
            Divider()
            TextEditor(text: $message)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(minHeight: 100, maxHeight: .infinity)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
                .overlay(alignment: .topLeading) {
                    if message.isEmpty {
                        Text("Message (optional)").foregroundStyle(.tertiary).padding(.horizontal, 11).padding(.vertical, 6).allowsHitTesting(false)
                    }
                }
                .accessibilityLabel("Message")
            Text(note)
                .font(.callout)
                .foregroundStyle(.secondary)
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.callout)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button {
                    forward()
                } label: {
                    if isWorking { ProgressView().controlSize(.small) } else { Text("Forward") }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(isWorking)
            }
        }
        .padding(20)
        .frame(width: 500)
        .frame(minHeight: 360)
        .recipientDropdownHost()
    }

    private func forward() {
        isWorking = true
        error = nil
        Task {
            // End editing so an address that was typed but not confirmed is added first.
            NSApp.keyWindow?.makeFirstResponder(nil)
            try? await Task.sleep(for: .milliseconds(60))
            guard !recipients.isEmpty else {
                error = "Add at least one person to forward it to."
                isWorking = false
                return
            }
            do {
                try await send(recipients, message.trimmingCharacters(in: .whitespacesAndNewlines))
                model.notice = "Forwarded “\(subject)”."
                dismiss()
            } catch {
                self.error = "Couldn't forward it. \(error.localizedDescription)"
            }
            isWorking = false
        }
    }
}
