import AppKit

/// Opens links, mail and meetings in other apps.
enum Launcher {
    static let preferAppsKey = "joinInDesktopApps"

    static func open(_ url: URL?) {
        guard let url, let scheme = url.scheme?.lowercased(),
              ["https", "http", "mailto", "msteams", "zoommtg"].contains(scheme) else { return }
        NSWorkspace.shared.open(url)
    }

    /// Joins an online meeting, in its desktop app when one is installed.
    static func join(_ url: URL?) {
        guard let url else { return }
        let preferApps = UserDefaults.standard.object(forKey: preferAppsKey) as? Bool ?? true
        if preferApps, let native = MeetingLink.nativeURL(for: url, canOpen: { NSWorkspace.shared.urlForApplication(toOpen: $0) != nil }) {
            open(native)
        } else {
            open(url)
        }
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    static func mail(to address: String, subject: String = "") {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = address
        if !subject.isEmpty { components.queryItems = [URLQueryItem(name: "subject", value: subject)] }
        open(components.url)
    }

    // Deep links into Teams; there is no built-in chat.
    static func chat(with email: String) { teams("chat", email) }
    static func call(_ email: String) { teams("call", email) }

    private static func teams(_ action: String, _ email: String) {
        let https = "https://teams.microsoft.com/l/\(action)/0/0?users=\(M365Client.escape(email))"
        if let native = URL(string: "msteams:" + https.dropFirst("https:".count)), NSWorkspace.shared.urlForApplication(toOpen: native) != nil {
            open(native)
        } else {
            open(URL(string: https))
        }
    }

    /// Starts a Teams chat with several people at once.
    static func groupChat(with emails: [String], topic: String, message: String = "") {
        guard !emails.isEmpty else { return }
        var components = URLComponents(string: "https://teams.microsoft.com/l/chat/0/0")
        components?.queryItems = [URLQueryItem(name: "users", value: emails.joined(separator: ","))]
            + (emails.count > 1 && !topic.isEmpty ? [URLQueryItem(name: "topicName", value: topic)] : [])
            + (message.isEmpty ? [] : [URLQueryItem(name: "message", value: message)])
        guard let https = components?.url else { return }
        if let native = URL(string: "msteams:" + https.absoluteString.dropFirst("https:".count)), NSWorkspace.shared.urlForApplication(toOpen: native) != nil {
            open(native)
        } else {
            open(https)
        }
    }
}
