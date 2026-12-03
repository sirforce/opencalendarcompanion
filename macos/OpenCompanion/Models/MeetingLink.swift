import Foundation

/// Finds online-meeting links in free text and works out how best to open them.
enum MeetingLink {
    enum Provider: String {
        case teams = "Teams"
        case zoom = "Zoom"
        case webex = "Webex"
        case meet = "Google Meet"
        case goTo = "GoTo"
        case chime = "Chime"
        case other = "Online"

        var symbol: String { "video.fill" }
        /// "Join Teams Meeting", or just "Join Meeting" for a provider we don't recognise.
        var joinTitle: String { self == .other ? "Join Meeting" : "Join \(rawValue) Meeting" }
    }

    // Hosts are anchored to the scheme so look-alikes (attackerzoom.us, zoom.us.attacker.com) never match.
    private static let pattern = #"https://(?:teams\.microsoft\.com/(?:l/meetup-join|meet)/|teams\.live\.com/meet|(?:[\w-]+\.)*(?:zoom\.us|zoom\.com|zoomgov\.com)/(?:j|my|w)/|meet\.google\.com/|(?:[\w-]+\.)*webex\.com/(?:meet|join|[\w.-]+/j\.php)|(?:[\w-]+\.)*gotomeeting\.com/join|(?:[\w-]+\.)*chime\.aws/)[^\s"'<>]*"#
    private static let regex = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])

    /// The first recognised meeting link in `text`, without trailing punctuation.
    static func find(in text: String?) -> URL? {
        guard let text, !text.isEmpty else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range), let r = Range(match.range, in: text) else { return nil }
        var link = String(text[r])
        while let last = link.last, ".,)>".contains(last) { link.removeLast() }
        return URL(string: link)
    }

    static func provider(for url: URL) -> Provider {
        let host = (url.host() ?? "").lowercased()
        func isHost(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
        if isHost("teams.microsoft.com") || isHost("teams.live.com") || isHost("teams.cloud.microsoft") { return .teams }
        if isHost("zoom.us") || isHost("zoom.com") || isHost("zoomgov.com") { return .zoom }
        if isHost("webex.com") { return .webex }
        if isHost("meet.google.com") { return .meet }
        if isHost("gotomeeting.com") || isHost("goto.com") { return .goTo }
        if isHost("chime.aws") { return .chime }
        return .other
    }

    /// A URL that opens the meeting straight in its desktop app, skipping the browser hand-off
    /// page, or nil when the link should just open in the browser. `canOpen` reports whether an
    /// app is registered for a URL's scheme.
    static func nativeURL(for url: URL, canOpen: (URL) -> Bool) -> URL? {
        guard url.scheme?.lowercased() == "https" else { return nil }
        let host = (url.host() ?? "").lowercased()
        switch provider(for: url) {
        case .teams where host == "teams.microsoft.com":
            guard let native = URL(string: "msteams:" + url.absoluteString.dropFirst("https:".count)), canOpen(native) else { return nil }
            return native
        case .zoom:
            // https://company.zoom.us/j/123456789?pwd=abc -> zoommtg://company.zoom.us/join?confno=123456789&pwd=abc
            let parts = url.path().split(separator: "/")
            guard parts.count >= 2, parts[0] == "j" || parts[0] == "w",
                  parts[1].allSatisfy(\.isNumber), !parts[1].isEmpty else { return nil }
            var native = URLComponents()
            native.scheme = "zoommtg"
            native.host = host
            native.path = "/join"
            var query = [URLQueryItem(name: "action", value: "join"), URLQueryItem(name: "confno", value: String(parts[1]))]
            let original = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            query += original.filter { ["pwd", "tk", "uname"].contains($0.name) }
            native.queryItems = query
            guard let result = native.url, canOpen(result) else { return nil }
            return result
        default:
            return nil
        }
    }
}
