import AppKit
import Observation
import SwiftUI

/// Drives the message body editor: applies formatting and reports what the selection has.
@Observable
final class RichTextController: NSObject, NSTextViewDelegate {
    enum ListKind { case bulleted, numbered }

    static let baseFont = NSFont.systemFont(ofSize: HTMLExport.baseSize)
    static let sizes: [(name: String, points: CGFloat)] = [("Small", 11), ("Normal", 14), ("Large", 18), ("Huge", 24)]
    /// Explicit sRGB colours, so they export the same in light and dark mode.
    static let colors: [(name: String, color: NSColor?)] = [
        ("Default", nil),
        ("Red", NSColor(srgbRed: 0.77, green: 0.06, blue: 0.12, alpha: 1)),
        ("Orange", NSColor(srgbRed: 0.85, green: 0.42, blue: 0.0, alpha: 1)),
        ("Green", NSColor(srgbRed: 0.07, green: 0.55, blue: 0.13, alpha: 1)),
        ("Blue", NSColor(srgbRed: 0.0, green: 0.44, blue: 0.83, alpha: 1)),
        ("Purple", NSColor(srgbRed: 0.44, green: 0.25, blue: 0.75, alpha: 1)),
        ("Gray", NSColor(srgbRed: 0.45, green: 0.45, blue: 0.47, alpha: 1)),
    ]

    private(set) var isBold = false
    private(set) var isItalic = false
    private(set) var isUnderlined = false
    private(set) var isStruck = false
    private(set) var alignment = NSTextAlignment.natural
    private(set) var list: ListKind?
    private(set) var hasSelection = false
    private(set) var isEmpty = true

    @ObservationIgnored weak var textView: NSTextView?

    static var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: baseFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: NSParagraphStyle.default]
    }

    var attributedText: NSAttributedString { textView?.attributedString() ?? NSAttributedString() }
    var html: String { HTMLExport.html(from: attributedText) }

    func setPlainText(_ text: String) {
        guard let textView else { return }
        textView.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: Self.baseAttributes))
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.typingAttributes = Self.baseAttributes
        refresh()
    }

    func focus() {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
    }

    // MARK: Delegate

    func textViewDidChangeSelection(_ notification: Notification) { refresh() }
    func textDidChange(_ notification: Notification) { refresh() }

    private func currentAttributes() -> [NSAttributedString.Key: Any] {
        guard let textView, let storage = textView.textStorage else { return [:] }
        let range = textView.selectedRange()
        if range.length > 0, range.location < storage.length { return storage.attributes(at: range.location, effectiveRange: nil) }
        return textView.typingAttributes
    }

    private func refresh() {
        guard let textView else { return }
        let attributes = currentAttributes()
        let traits = ((attributes[.font] as? NSFont) ?? Self.baseFont).fontDescriptor.symbolicTraits
        isBold = traits.contains(.bold)
        isItalic = traits.contains(.italic)
        isUnderlined = (attributes[.underlineStyle] as? Int ?? 0) != 0 && attributes[.link] == nil
        isStruck = (attributes[.strikethroughStyle] as? Int ?? 0) != 0
        let style = attributes[.paragraphStyle] as? NSParagraphStyle
        alignment = style?.alignment ?? .natural
        list = style?.textLists.last.map { $0.markerFormat == .decimal ? .numbered : .bulleted }
        hasSelection = textView.selectedRange().length > 0
        isEmpty = textView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: Character formatting

    /// Changes one attribute over the selection, or for what is typed next when nothing is selected.
    private func apply(_ change: (inout [NSAttributedString.Key: Any]) -> Void) {
        guard let textView, let storage = textView.textStorage else { return }
        let range = textView.selectedRange()
        if range.length == 0 {
            var attributes = textView.typingAttributes
            change(&attributes)
            textView.typingAttributes = attributes
        } else if textView.shouldChangeText(in: range, replacementString: nil) {
            storage.beginEditing()
            storage.enumerateAttributes(in: range) { attributes, runRange, _ in
                var updated = attributes
                change(&updated)
                storage.setAttributes(updated, range: runRange)
            }
            storage.endEditing()
            textView.didChangeText()
        }
        refresh()
    }

    private func toggle(_ trait: NSFontDescriptor.SymbolicTraits, on: Bool) {
        apply { attributes in
            let font = (attributes[.font] as? NSFont) ?? Self.baseFont
            var traits = font.fontDescriptor.symbolicTraits
            if on { traits.insert(trait) } else { traits.remove(trait) }
            attributes[.font] = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(traits), size: font.pointSize) ?? font
        }
    }

    func toggleBold() { toggle(.bold, on: !isBold) }
    func toggleItalic() { toggle(.italic, on: !isItalic) }

    func toggleUnderline() {
        let on = !isUnderlined
        apply { $0[.underlineStyle] = on ? NSUnderlineStyle.single.rawValue : nil }
    }

    func toggleStrikethrough() {
        let on = !isStruck
        apply { $0[.strikethroughStyle] = on ? NSUnderlineStyle.single.rawValue : nil }
    }

    func setSize(_ points: CGFloat) {
        apply { attributes in
            let font = (attributes[.font] as? NSFont) ?? Self.baseFont
            attributes[.font] = NSFont(descriptor: font.fontDescriptor, size: points) ?? font
        }
    }

    func setColor(_ color: NSColor?) {
        apply { $0[.foregroundColor] = color ?? NSColor.labelColor }
    }

    func clearFormatting() {
        apply { attributes in
            let style = attributes[.paragraphStyle]
            attributes = Self.baseAttributes
            if let style { attributes[.paragraphStyle] = style }
        }
    }

    /// Links the selection to `address`, or inserts the address as a link when nothing is selected.
    func insertLink(_ address: String) {
        guard let textView, let storage = textView.textStorage else { return }
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if !text.contains(":") { text = (Recipient.isValid(text) ? "mailto:" : "https://") + text }
        guard let url = URL(string: text) else { return }
        let range = textView.selectedRange()
        if range.length > 0 {
            guard textView.shouldChangeText(in: range, replacementString: nil) else { return }
            storage.addAttribute(.link, value: url, range: range)
        } else {
            var attributes = textView.typingAttributes
            attributes[.link] = url
            let link = NSAttributedString(string: address.trimmingCharacters(in: .whitespacesAndNewlines), attributes: attributes)
            guard textView.shouldChangeText(in: range, replacementString: link.string) else { return }
            storage.insert(link, at: range.location)
        }
        textView.didChangeText()
        refresh()
    }

    // MARK: Paragraph formatting

    func setAlignment(_ alignment: NSTextAlignment) {
        guard let textView else { return }
        textView.setAlignment(alignment, range: paragraphRange())
        var typing = textView.typingAttributes
        let style = ((typing[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
        style.alignment = alignment
        typing[.paragraphStyle] = style
        textView.typingAttributes = typing
        textView.didChangeText()
        refresh()
    }

    private func paragraphRange() -> NSRange {
        guard let textView else { return NSRange() }
        return (textView.string as NSString).paragraphRange(for: textView.selectedRange())
    }

    /// Turns the selected paragraphs into a list, or back into plain paragraphs if they already are one.
    func toggleList(_ kind: ListKind) {
        guard let textView, let storage = textView.textStorage else { return }
        let whole = paragraphRange()
        var paragraphs: [NSRange] = []
        var location = whole.location
        repeat {
            let range = (storage.string as NSString).paragraphRange(for: NSRange(location: location, length: 0))
            paragraphs.append(range)
            location = NSMaxRange(range)
        } while location < NSMaxRange(whole)

        let turningOff = list == kind
        guard textView.shouldChangeText(in: whole, replacementString: nil) else { return }
        let textList = NSTextList(markerFormat: kind == .numbered ? .decimal : .disc, options: 0)
        let listStyle = NSMutableParagraphStyle()
        listStyle.textLists = [textList]
        listStyle.headIndent = 36
        listStyle.tabStops = [NSTextTab(textAlignment: .left, location: 14), NSTextTab(textAlignment: .left, location: 36)]
        let style: NSParagraphStyle = turningOff ? .default : listStyle

        storage.beginEditing()
        // Back to front, so the ranges of earlier paragraphs stay valid as text is added and removed.
        for (index, range) in paragraphs.enumerated().reversed() {
            let text = (storage.string as NSString).substring(with: range)
            let oldMarker = HTMLExport.markerLength(in: text)
            var length = range.length
            if oldMarker > 0 {
                storage.deleteCharacters(in: NSRange(location: range.location, length: oldMarker))
                length -= oldMarker
            }
            if !turningOff {
                var attributes = range.location < storage.length && length > 0
                    ? storage.attributes(at: range.location, effectiveRange: nil) : textView.typingAttributes
                attributes[.link] = nil
                let marker = "\t\(textList.marker(forItemNumber: index + 1))\t"
                storage.insert(NSAttributedString(string: marker, attributes: attributes), at: range.location)
                length += (marker as NSString).length
            }
            if length > 0 { storage.addAttribute(.paragraphStyle, value: style, range: NSRange(location: range.location, length: length)) }
        }
        storage.endEditing()
        var typing = textView.typingAttributes
        typing[.paragraphStyle] = style
        textView.typingAttributes = typing
        textView.didChangeText()
        refresh()
    }
}

/// A rich text view for the message body, with spelling, undo and link detection.
struct RichTextEditor: NSViewRepresentable {
    let controller: RichTextController
    var initialText = ""

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        guard let textView = scroll.documentView as? NSTextView else { return scroll }
        textView.isRichText = true
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.drawsBackground = false
        textView.isAutomaticLinkDetectionEnabled = true
        textView.isContinuousSpellCheckingEnabled = true
        textView.textContainerInset = NSSize(width: 14, height: 12)
        textView.typingAttributes = RichTextController.baseAttributes
        textView.delegate = controller
        textView.setAccessibilityLabel("Message")
        controller.textView = textView
        controller.setPlainText(initialText)
        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {}
}

/// Bold, italic, lists and the rest, above the message body.
struct FormattingBar: View {
    let controller: RichTextController
    @State private var showingLink = false
    @State private var linkAddress = ""

    var body: some View {
        HStack(spacing: 2) {
            toggle("Bold", "bold", controller.isBold) { controller.toggleBold() }
                .keyboardShortcut("b")
            toggle("Italic", "italic", controller.isItalic) { controller.toggleItalic() }
                .keyboardShortcut("i")
            toggle("Underline", "underline", controller.isUnderlined) { controller.toggleUnderline() }
                .keyboardShortcut("u")
            toggle("Strikethrough", "strikethrough", controller.isStruck) { controller.toggleStrikethrough() }
            separator
            Menu {
                ForEach(RichTextController.sizes, id: \.name) { size in
                    Button(size.name) { controller.setSize(size.points) }
                }
            } label: {
                Image(systemName: "textformat.size")
            }
            .help("Text size")
            Menu {
                ForEach(RichTextController.colors, id: \.name) { entry in
                    Button {
                        controller.setColor(entry.color)
                    } label: {
                        Label(entry.name, systemImage: "circle.fill")
                            .foregroundStyle(entry.color.map { Color(nsColor: $0) } ?? Color.primary)
                    }
                }
            } label: {
                Image(systemName: "paintpalette")
            }
            .help("Text colour")
            separator
            toggle("Bulleted List", "list.bullet", controller.list == .bulleted) { controller.toggleList(.bulleted) }
            toggle("Numbered List", "list.number", controller.list == .numbered) { controller.toggleList(.numbered) }
            separator
            toggle("Align Left", "text.alignleft", controller.alignment == .left) { controller.setAlignment(.left) }
            toggle("Center", "text.aligncenter", controller.alignment == .center) { controller.setAlignment(.center) }
            toggle("Align Right", "text.alignright", controller.alignment == .right) { controller.setAlignment(.right) }
            separator
            toggle("Link", "link", false) {
                linkAddress = ""
                showingLink = true
            }
            .keyboardShortcut("k")
            .popover(isPresented: $showingLink, arrowEdge: .bottom) {
                HStack {
                    TextField("https://example.com", text: $linkAddress)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 260)
                        .onSubmit(addLink)
                    Button(controller.hasSelection ? "Link Selection" : "Insert", action: addLink)
                        .disabled(linkAddress.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(12)
            }
            toggle("Clear Formatting", "eraser", false) { controller.clearFormatting() }
            Spacer(minLength: 0)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
    }

    private var separator: some View {
        Divider().frame(height: 16).padding(.horizontal, 4)
    }

    private func addLink() {
        controller.insertLink(linkAddress)
        showingLink = false
    }

    private func toggle(_ title: String, _ symbol: String, _ isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 26, height: 22)
                .background(isOn ? AnyShapeStyle(.selection) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 5))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
