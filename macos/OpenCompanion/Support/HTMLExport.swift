import AppKit

/// Turns the editor's rich text into the simple, inline-styled HTML that mail clients keep.
enum HTMLExport {
    /// The editor's default text size; text at this size inherits the message's base size.
    static let baseSize: CGFloat = 14
    static let wrapperStyle = "font-family:Aptos,Calibri,'Segoe UI',Helvetica,Arial,sans-serif;font-size:11pt"

    static func html(from text: NSAttributedString) -> String {
        let string = text.string as NSString
        var out = ""
        var openList: String?
        var location = 0
        while location < string.length {
            let paragraph = string.paragraphRange(for: NSRange(location: location, length: 0))
            var content = paragraph
            while content.length > 0, [0x0A, 0x0D, 0x2029].contains(Int(string.character(at: NSMaxRange(content) - 1))) {
                content.length -= 1
            }
            let style = text.attribute(.paragraphStyle, at: paragraph.location, effectiveRange: nil) as? NSParagraphStyle
            let list = style?.textLists.last
            let tag = list.map { isOrdered($0) ? "ol" : "ul" }
            if tag != openList {
                if let openList { out += "</\(openList)>" }
                if let tag { out += "<\(tag)>" }
                openList = tag
            }
            if list != nil {
                let marker = markerLength(in: string.substring(with: content))
                content = NSRange(location: content.location + marker, length: content.length - marker)
                out += "<li>\(runs(text, in: content))</li>"
            } else {
                let align: String
                switch style?.alignment {
                case .center: align = " style=\"text-align:center\""
                case .right: align = " style=\"text-align:right\""
                default: align = ""
                }
                out += "<div\(align)>\(content.length == 0 ? "<br>" : runs(text, in: content))</div>"
            }
            location = NSMaxRange(paragraph)
        }
        if let openList { out += "</\(openList)>" }
        return "<div style=\"\(wrapperStyle)\">\(out)</div>"
    }

    /// The length of the "<tab>marker<tab>" prefix a list paragraph starts with.
    static func markerLength(in paragraph: String) -> Int {
        guard let match = paragraph.prefixMatch(of: #/\t[^\t\n]*\t/#) else { return 0 }
        return (String(match.0) as NSString).length
    }

    private static func isOrdered(_ list: NSTextList) -> Bool {
        let format = list.markerFormat.rawValue
        return ["decimal", "alpha", "roman", "latin", "octal", "hex"].contains { format.contains($0) }
    }

    private static func runs(_ text: NSAttributedString, in range: NSRange) -> String {
        var out = ""
        text.enumerateAttributes(in: range) { attributes, runRange, _ in
            var piece = escape((text.string as NSString).substring(with: runRange))
            guard !piece.isEmpty else { return }
            var css: [String] = []
            if let font = attributes[.font] as? NSFont {
                let traits = font.fontDescriptor.symbolicTraits
                if traits.contains(.bold) { piece = "<b>\(piece)</b>" }
                if traits.contains(.italic) { piece = "<i>\(piece)</i>" }
                if abs(font.pointSize - baseSize) > 0.5 {
                    let points = (font.pointSize * 11 / baseSize * 2).rounded() / 2
                    css.append("font-size:" + (points == points.rounded() ? String(Int(points)) : String(format: "%.1f", Double(points))) + "pt")
                }
            }
            if let underline = attributes[.underlineStyle] as? Int, underline != 0, attributes[.link] == nil { piece = "<u>\(piece)</u>" }
            if let strike = attributes[.strikethroughStyle] as? Int, strike != 0 { piece = "<s>\(piece)</s>" }
            // Semantic colours (the editor's default text colour) depend on light or dark mode
            // here, so only colours someone actually chose are sent.
            if let color = attributes[.foregroundColor] as? NSColor, color.type == .componentBased, attributes[.link] == nil,
               let rgb = color.usingColorSpace(.sRGB) {
                css.append(String(format: "color:#%02x%02x%02x", Int((rgb.redComponent * 255).rounded()),
                                  Int((rgb.greenComponent * 255).rounded()), Int((rgb.blueComponent * 255).rounded())))
            }
            if !css.isEmpty { piece = "<span style=\"\(css.joined(separator: ";"))\">\(piece)</span>" }
            if let link = linkURL(attributes[.link]) { piece = "<a href=\"\(escape(link))\">\(piece)</a>" }
            out += piece
        }
        return out
    }

    private static func linkURL(_ value: Any?) -> String? {
        let text = (value as? URL)?.absoluteString ?? (value as? String)
        guard let text, let scheme = URL(string: text)?.scheme?.lowercased(), ["https", "http", "mailto"].contains(scheme) else { return nil }
        return text
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "\u{2028}", with: "<br>")
            .replacingOccurrences(of: "\t", with: "&emsp;")
    }
}
