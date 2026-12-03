import SwiftUI

/// Confirms cancelling a meeting you organize (with a message to everyone invited), or
/// deleting an event that is only on your own calendar.
struct CancelMeetingSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let event: CalendarEvent
    /// How many other people are invited. None means there is nobody to tell.
    let attendeeCount: Int

    @State private var message = ""
    @State private var wholeSeries = false
    @State private var isWorking = false
    @State private var error: String?

    private var hasAttendees: Bool { attendeeCount > 0 }
    private var canChooseSeries: Bool { event.isRecurring && event.seriesMasterID != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(hasAttendees ? "Cancel Meeting" : "Delete Event")
                    .font(.title2.weight(.bold))
                Text(event.subject).lineLimit(2)
                Text(event.isAllDay ? event.start.formatted(.dateTime.weekday(.wide).month().day()) + ", all day"
                     : event.start.formatted(.dateTime.weekday(.wide).month().day()) + ", " + Formats.timeRange(event))
                    .foregroundStyle(.secondary)
            }

            if canChooseSeries {
                Picker("Cancel", selection: $wholeSeries) {
                    Text("Only this meeting").tag(false)
                    Text("The whole series").tag(true)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            }

            if hasAttendees {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Message to the \(attendeeCount) \(attendeeCount == 1 ? "person" : "people") invited (optional)")
                        .foregroundStyle(.secondary)
                    TextEditor(text: $message)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(minHeight: 90, maxHeight: .infinity)
                        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
                        .accessibilityLabel("Message to attendees")
                }
                Text("Everyone invited is told the meeting is cancelled, and it is removed from their calendars.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Text("Nobody else is on this event, so it is simply removed from your calendar.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.callout)
            }

            HStack {
                Spacer()
                Button(hasAttendees ? "Keep Meeting" : "Keep Event") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(role: .destructive) {
                    confirm()
                } label: {
                    if isWorking {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(hasAttendees ? (wholeSeries ? "Cancel Series" : "Cancel Meeting") : (wholeSeries ? "Delete Series" : "Delete Event"))
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(isWorking)
            }
        }
        .padding(20)
        .frame(width: 460)
        .frame(minHeight: hasAttendees ? 340 : 200)
    }

    private func confirm() {
        isWorking = true
        error = nil
        Task {
            do {
                try await model.calendar.cancel(event, comment: message.trimmingCharacters(in: .whitespacesAndNewlines),
                                                hasAttendees: hasAttendees, wholeSeries: wholeSeries)
                if model.selectedEvent?.id == event.id { model.selectedEvent = nil }
                dismiss()
            } catch {
                self.error = (hasAttendees ? "Couldn't cancel the meeting. " : "Couldn't delete the event. ") + error.localizedDescription
            }
            isWorking = false
        }
    }
}
