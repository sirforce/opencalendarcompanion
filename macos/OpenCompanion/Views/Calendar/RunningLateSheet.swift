import SwiftUI

/// Tells people on a meeting that you're running late, after showing exactly what will be sent and to whom.
struct RunningLateSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let event: CalendarEvent

    enum Channel: String, CaseIterable, Identifiable {
        case email = "Email", teams = "Teams message"
        var id: String { rawValue }
    }

    @State private var minutes = 5
    @State private var audience = AppModel.LateAudience.everyone
    @State private var channel = Channel.email
    @State private var message = AppModel.lateMessage(minutes: 5)
    /// Once the wording has been edited, changing the minutes no longer rewrites it.
    @State private var edited = false
    @State private var people: (required: [Recipient], optional: [Recipient])?
    @State private var isWorking = false
    @State private var error: String?
    @State private var savedWording = false

    private var recipients: [Recipient] {
        guard let people else { return [] }
        if audience == .organizer { return people.required.filter { $0.id == event.organizerEmail?.lowercased() } }
        return people.required + people.optional
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Running Late").font(.title2.weight(.bold))
                Text(event.subject).lineLimit(2)
                Text(Formats.timeRange(event)).foregroundStyle(.secondary)
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text("How late").foregroundStyle(.secondary)
                    Picker("How late", selection: $minutes) {
                        ForEach([5, 10, 15, 20, 30], id: \.self) { Text("\($0) minutes").tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                GridRow {
                    Text("Tell").foregroundStyle(.secondary)
                    Picker("Tell", selection: $audience) {
                        if !event.isOrganizer { Text("The organizer").tag(AppModel.LateAudience.organizer) }
                        Text("Everyone").tag(AppModel.LateAudience.everyone)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                GridRow {
                    Text("By").foregroundStyle(.secondary)
                    Picker("By", selection: $channel) {
                        ForEach(Channel.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
            }
            TextEditor(text: Binding(get: { message }, set: { message = $0; edited = true; savedWording = false }))
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(minHeight: 70, maxHeight: .infinity)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
                .accessibilityLabel("Message")
            Group {
                if people == nil {
                    Text("Finding who is on the meeting…")
                } else if recipients.isEmpty {
                    Text("There is nobody else on this meeting to tell.")
                } else {
                    let names = recipients.prefix(4).map(\.label).joined(separator: "; ") + (recipients.count > 4 ? " and \(recipients.count - 4) more" : "")
                    Text(channel == .email ? "Emails \(names) as soon as you click Send." : "Opens a Teams chat with \(names), with the message ready for you to send.")
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.callout)
            }
            HStack {
                // Keeps this wording for next time, with the number of minutes filled in to suit.
                Button(savedWording ? "Saved" : "Save as My Wording") {
                    UserDefaults.standard.set(AppModel.lateTemplate(from: message, minutes: minutes), forKey: AppModel.lateTemplateKey)
                    savedWording = true
                    edited = false
                }
                .disabled(savedWording || !edited || message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("Use this wording whenever you're running late")
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button {
                    send()
                } label: {
                    if isWorking { ProgressView().controlSize(.small) } else { Text(channel == .email ? "Send" : "Open Teams") }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isWorking || recipients.isEmpty || message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 460)
        .frame(minHeight: 380)
        .onChange(of: minutes) { if !edited { message = AppModel.lateMessage(minutes: minutes) } }
        .task {
            if event.isOrganizer { audience = .everyone }
            people = await model.participants(of: event)
        }
    }

    private func send() {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if channel == .teams {
            Launcher.groupChat(with: recipients.map(\.email), topic: event.subject, message: text)
            dismiss()
            return
        }
        isWorking = true
        error = nil
        Task {
            do {
                try await model.sendRunningLate(for: event, to: recipients, message: text)
                dismiss()
            } catch {
                self.error = "Couldn't send it. \(error.localizedDescription)"
            }
            isWorking = false
        }
    }
}
