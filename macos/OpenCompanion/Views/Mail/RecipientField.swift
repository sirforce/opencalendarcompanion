import SwiftUI

/// Lays chips out in rows and gives the last view (the text field) the rest of its row.
struct ChipFlowLayout: Layout {
    var spacing: CGFloat = 5
    var minimumFieldWidth: CGFloat = 150

    private func frames(in width: CGFloat, subviews: Subviews) -> [CGRect] {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for (index, subview) in subviews.enumerated() {
            let isField = index == subviews.count - 1
            var size = subview.sizeThatFits(.unspecified)
            if isField { size.width = minimumFieldWidth }
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            if isField { size.width = max(minimumFieldWidth, width - x) }
            frames.append(CGRect(x: x, y: y, width: min(size.width, width), height: size.height))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return frames
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 400
        let all = frames(in: width, subviews: subviews)
        return CGSize(width: width, height: all.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let all = frames(in: bounds.width, subviews: subviews)
        // Centre each view on its row so chips and the field share a baseline.
        for (subview, frame) in zip(subviews, all) {
            let rowHeight = all.filter { $0.minY == frame.minY }.map(\.height).max() ?? frame.height
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY + (rowHeight - frame.height) / 2),
                          proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }
}

/// A people-picker list waiting to be drawn above the rest of its window.
struct RecipientDropdown {
    let bounds: Anchor<CGRect>
    let leading: CGFloat
    let content: AnyView
}

struct RecipientDropdownKey: PreferenceKey {
    static let defaultValue: [RecipientDropdown] = []
    static func reduce(value: inout [RecipientDropdown], nextValue: () -> [RecipientDropdown]) { value += nextValue() }
}

extension View {
    /// Put this on the root of any window or sheet that contains `RecipientField`s: it is where
    /// their suggestion lists are drawn, just under the field they belong to.
    func recipientDropdownHost() -> some View {
        overlayPreferenceValue(RecipientDropdownKey.self) { dropdowns in
            GeometryReader { proxy in
                ForEach(Array(dropdowns.enumerated()), id: \.offset) { _, dropdown in
                    let field = proxy[dropdown.bounds]
                    dropdown.content
                        .fixedSize(horizontal: false, vertical: true)
                        .offset(x: field.minX + dropdown.leading, y: field.maxY + 2)
                }
            }
        }
    }
}

/// One address line (To, Cc or Bcc): chips for the people added, and a field that suggests
/// people you've written to before and people from the directory as you type.
struct RecipientField: View {
    @Environment(AppModel.self) private var model
    let label: String
    @Binding var recipients: [Recipient]
    /// Everyone already on the message, so they aren't suggested again.
    var taken: Set<String>
    var labelWidth: CGFloat = 54

    @State private var text = ""
    @State private var suggestions: [MailStore.Suggestion] = []
    @State private var highlighted = 0
    @State private var isSearching = false
    @FocusState private var focused: Bool

    private var showsDropdown: Bool { focused && (!suggestions.isEmpty || isSearching) }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: labelWidth, alignment: .trailing)
            ChipFlowLayout {
                ForEach(recipients) { recipient in
                    RecipientChip(recipient: recipient) { recipients.removeAll { $0.id == recipient.id } }
                }
                TextField("", text: $text, prompt: recipients.isEmpty ? Text("Name or email address") : nil)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .accessibilityLabel(label)
                    .onSubmit { commit() }
                    .onKeyPress(.downArrow) { move(1) }
                    .onKeyPress(.upArrow) { move(-1) }
                    .onKeyPress(.tab) {
                        // Tab takes the highlighted person while a name is half typed; otherwise it moves on.
                        guard !text.trimmingCharacters(in: .whitespaces).isEmpty, suggestions.indices.contains(highlighted) else { return .ignored }
                        add(suggestions[highlighted].recipient)
                        return .handled
                    }
                    .onKeyPress(.delete) {
                        guard text.isEmpty, !recipients.isEmpty else { return .ignored }
                        recipients.removeLast()
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        guard !suggestions.isEmpty else { return .ignored }
                        suggestions = []
                        return .handled
                    }
            }
        }
        .padding(.vertical, 6)
        .contentShape(.rect)
        .onTapGesture { focused = true }
        // The list is handed up to the window's top layer (see `recipientDropdownHost`), so it
        // floats over everything below instead of pushing the form down or being drawn over.
        .anchorPreference(key: RecipientDropdownKey.self, value: .bounds) { bounds in
            showsDropdown ? [RecipientDropdown(bounds: bounds, leading: labelWidth + 8, content: AnyView(dropdown))] : []
        }
        .onChange(of: text) { _, value in
            // A comma or semicolon ends an address, as it does in Outlook and Mail.
            guard let last = value.last, ",;".contains(last) else { return }
            text = String(value.dropLast())
            commit()
        }
        .onChange(of: focused) { _, isFocused in
            if !isFocused { commitTyped() }
        }
        .task(id: "\(text)|\(focused)|\(taken.count)") {
            isSearching = false
            guard focused else {
                suggestions = []
                return
            }
            // Remembered people appear at once; the directory after a pause in typing.
            let typed = text.trimmingCharacters(in: .whitespaces)
            suggestions = model.mail.rememberedSuggestions(matching: typed, excluding: taken, limit: typed.isEmpty ? 5 : 3)
            highlighted = 0
            guard typed.count >= 2 else { return }
            isSearching = true
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let found = await model.mail.suggestions(for: typed, excluding: taken)
            guard !Task.isCancelled else { return }
            suggestions = found
            highlighted = min(highlighted, max(0, found.count - 1))
            isSearching = false
        }
    }

    private var dropdown: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, suggestion in
                Button {
                    add(suggestion.recipient)
                } label: {
                    HStack(spacing: 9) {
                        AvatarView(person: Person(name: suggestion.recipient.label, email: suggestion.recipient.email), size: 28)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(suggestion.recipient.label)
                                .fontWeight(.medium)
                                .lineLimit(1)
                            Text(suggestion.detail.isEmpty ? suggestion.recipient.email : suggestion.detail)
                                .font(.caption)
                                .foregroundStyle(index == highlighted ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        if suggestion.isRemembered {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.caption)
                                .foregroundStyle(index == highlighted ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.tertiary))
                                .help("You've written to them before")
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .foregroundStyle(index == highlighted ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    .background(index == highlighted ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 6))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(suggestion.recipient.email)
                .onHover { if $0 { highlighted = index } }
            }
            if isSearching {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Searching the directory…")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            } else if !suggestions.isEmpty {
                Text("↑↓ to choose · Return or Tab to add")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 8)
                    .padding(.top, 3)
            }
        }
        .padding(5)
        .frame(width: 340, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator) }
        .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
    }

    private func move(_ step: Int) -> KeyPress.Result {
        guard !suggestions.isEmpty else { return .ignored }
        highlighted = (highlighted + step + suggestions.count) % suggestions.count
        return .handled
    }

    private func add(_ recipient: Recipient) {
        if !taken.contains(recipient.id) { recipients.append(recipient) }
        text = ""
    }

    /// Return takes the highlighted suggestion when one matches what was typed, else the typed address.
    private func commit() {
        let typed = text.trimmingCharacters(in: .whitespaces)
        if !typed.isEmpty, suggestions.indices.contains(highlighted), Recipient.parse(typed) == nil {
            add(suggestions[highlighted].recipient)
        } else {
            commitTyped()
        }
    }

    private func commitTyped() {
        if let recipient = Recipient.parse(text) { add(recipient) }
    }
}

private struct RecipientChip: View {
    let recipient: Recipient
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 3) {
            Text(recipient.label).lineLimit(1)
            Button("Remove \(recipient.label)", systemImage: "xmark", action: remove)
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .padding(.leading, 8)
        .padding(.trailing, 6)
        .padding(.vertical, 2)
        .background(Color.accentColor.opacity(0.18), in: .capsule)
        .help(recipient.email)
        .contextMenu {
            Button("Copy Address") { Launcher.copy(recipient.email) }
            Button("Remove", action: remove)
        }
    }
}
