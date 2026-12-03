import SwiftUI

/// A contact card: photo, title, ways to reach them, contact details and their place in the org.
struct PersonCardView: View {
    @Environment(AppModel.self) private var model
    let person: Person

    @State private var org: OrgView?
    @State private var orgError: String?
    @State private var copied: String?

    /// The person as first clicked, filled in with what the directory knows.
    private var shown: Person { org.map { person.merging($0.person) } ?? person }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if model.personPath.count > 1 {
                    Button("Back", systemImage: "chevron.left") { model.personPath.removeLast() }
                        .buttonStyle(.link)
                        .keyboardShortcut(.cancelAction)
                }
                header
                if let email = shown.email { actions(email) }
                facts
                if let email = shown.email { PersonAvailability(model: model, name: shown.name, email: email) }
                orgSection
            }
            .padding(24)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: "\(person.id)#\(model.people.revision)") {
            orgError = nil
            do {
                org = try await model.people.org(for: person)
            } catch is CancellationError {
            } catch {
                orgError = error.localizedDescription
            }
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            AvatarView(person: shown, size: 84)
            VStack(alignment: .leading, spacing: 3) {
                Text(shown.name)
                    .font(.title2.weight(.bold))
                    .textSelection(.enabled)
                if let title = shown.title {
                    Text(title).textSelection(.enabled)
                }
                if let department = shown.department {
                    Text(department).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if let presence = model.people.presence(of: shown) {
                    Label(presence.title, systemImage: presence.availability.symbol)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(presence.availability.color)
                        .padding(.top, 2)
                }
            }
        }
    }

    private func actions(_ email: String) -> some View {
        let isFavorite = model.people.isFavorite(shown)
        return HStack(spacing: 10) {
            CardAction("Chat", symbol: "bubble.left.fill") { Launcher.chat(with: email) }
            CardAction("Call", symbol: "phone.fill") { Launcher.call(email) }
            CardAction("Email", symbol: "envelope.fill") { model.compose(toAddress: email, name: shown.name) }
            CardAction("Meet", symbol: "calendar.badge.plus") { model.newMeeting(withAddress: email, name: shown.name) }
            CardAction(isFavorite ? "Favorite" : "Add", symbol: isFavorite ? "star.fill" : "star", tint: isFavorite ? .yellow : nil) {
                model.people.toggleFavorite(shown)
            }
        }
    }

    @ViewBuilder private var facts: some View {
        let rows: [(label: String, value: String, copyable: Bool)] =
            [shown.email.map { ("Email", $0, true) }].compactMap { $0 }
            + shown.phones.map { ("Phone", $0, true) }
            + [shown.office.map { ("Office", $0, false) }, shown.place.map { ("Location", $0, false) },
               shown.company.map { ("Company", $0, false) }].compactMap { $0 }
        if !rows.isEmpty {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 10) {
                ForEach(rows, id: \.value) { row in
                    GridRow {
                        Text(row.label)
                            .foregroundStyle(.secondary)
                            .gridColumnAlignment(.trailing)
                        HStack(spacing: 6) {
                            Text(row.value).textSelection(.enabled)
                            if row.copyable {
                                Button(copied == row.value ? "Copied" : "Copy \(row.label)",
                                       systemImage: copied == row.value ? "checkmark" : "doc.on.doc") {
                                    Launcher.copy(row.value)
                                    copied = row.value
                                    Task {
                                        try? await Task.sleep(for: .seconds(2))
                                        if copied == row.value { copied = nil }
                                    }
                                }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.borderless)
                                .help("Copy \(row.label.lowercased())")
                            }
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
        }
    }

    @ViewBuilder private var orgSection: some View {
        if let org {
            OrgSections(org: org)
                .padding(.horizontal, -8)
        } else if let orgError {
            Label("No org chart for this person. \(orgError)", systemImage: "point.3.connected.trianglepath.dotted")
                .foregroundStyle(.secondary)
        } else {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Loading org chart…").foregroundStyle(.secondary)
            }
        }
    }
}

private struct CardAction: View {
    let title: String
    let symbol: String
    var tint: Color?
    let action: () -> Void

    init(_ title: String, symbol: String, tint: Color? = nil, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.tint = tint
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(Color.accentColor))
                    .frame(height: 22)
                Text(title).font(.caption)
            }
            .frame(width: 66, height: 52)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
    }
}

/// When someone is free today, from their free/busy, and what's on their calendar if they share it.
/// (Teams presence isn't available to this sign-in, so this is calendar-based.)
private struct PersonAvailability: View {
    let model: AppModel
    let name: String
    let email: String

    @State private var freeBusy: FreeBusy?
    @State private var theirEvents: [CalendarEvent] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let freeBusy, let slots = freeBusy.people[email.lowercased()], slots.contains(where: { $0 != .unknown }) {
                let now = model.calendar.now
                SectionTitle("Today")
                Label(Self.statusLine(slots, freeBusy: freeBusy, now: now), systemImage: "calendar.badge.clock")
                let hours = model.calendar.workingHours
                let range = max(0, hours.start / 30 - 2)..<min(slots.count, hours.end / 30 + 2)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 1) {
                        ForEach(Array(range), id: \.self) { slot in
                            Rectangle()
                                .fill(slots[slot].color)
                                .frame(height: 14)
                                .overlay(alignment: .top) { if freeBusy.slotIndex(for: now) == slot { Color.red.frame(height: 2) } }
                                .help("\(freeBusy.date(ofSlot: slot).shortTime): \(slots[slot].title)")
                        }
                    }
                    .clipShape(.rect(cornerRadius: 3))
                    HStack {
                        Text(freeBusy.date(ofSlot: range.lowerBound).shortTime)
                        Spacer()
                        Text(freeBusy.date(ofSlot: range.upperBound).shortTime)
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Free/busy today")
            }
            if !theirEvents.isEmpty {
                SectionTitle("On Their Calendar").padding(.top, 4)
                ForEach(theirEvents.prefix(8)) { event in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(event.isAllDay ? "All day" : Formats.timeRange(event))
                            .font(.callout)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 150, alignment: .leading)
                        Text(event.subject).lineLimit(1)
                        if !event.start.isSameDay(as: model.calendar.now) {
                            Text(event.start.formatted(.dateTime.weekday(.abbreviated))).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .task(id: "\(email)#\(model.calendar.revision)") {
            let today = Date().startOfDay
            freeBusy = try? await model.calendar.freeBusy(for: [email], from: today, to: today.adding(days: 1), ignoring: nil)
            // Only works when they have shared their calendar with you; otherwise this stays empty.
            theirEvents = ((try? await model.calendar.events(of: email, from: Date(), to: today.adding(days: 2))) ?? []).filter { !$0.isCancelled }
        }
    }

    /// "Free now, until 2:00 PM" or "Busy until 3:30 PM".
    static func statusLine(_ slots: [BusyStatus], freeBusy: FreeBusy, now: Date) -> String {
        let index = min(max(0, freeBusy.slotIndex(for: now)), slots.count - 1)
        let status = slots[index]
        let isFree = status.isAvailable || status == .unknown
        let change = slots[index...].firstIndex { ($0.isAvailable || $0 == .unknown) != isFree }
        let until = change.map { " until \(freeBusy.date(ofSlot: $0).shortTime)" } ?? " for the rest of the day"
        return isFree ? "Free now,\(until)" : "\(status.title)\(until)"
    }
}
