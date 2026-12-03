import Foundation

enum TokenResource: String, CaseIterable {
    /// The Outlook REST API and Outlook's people search and photo services.
    case outlook
    /// Microsoft Graph, used for the org chart.
    case graph
    /// The Teams presence service, used for availability dots.
    case presence
}

enum AuthError: LocalizedError {
    case cancelled
    case unavailable

    var errorDescription: String? {
        switch self {
        case .cancelled: "Sign-in was cancelled."
        case .unavailable: "That service isn't available for this account."
        }
    }
}

protocol TokenProviding: AnyObject {
    /// The origin Outlook on the web is served from for this account, e.g. https://outlook.office.com.
    var host: String { get }
    /// A complete Authorization header value ("Bearer ...").
    func token(for resource: TokenResource) async throws -> String
    func invalidate(_ resource: TokenResource)
    /// Where Teams presence is asked for, as Outlook on the web does it.
    var presenceURL: String { get }
}

extension TokenProviding {
    var presenceURL: String { "https://teams.cloud.microsoft/ups/global/v1/presence/getpresence" }
}

/// Decides which service a token seen in Outlook on the web belongs to.
enum TokenClassifier {
    static let outlookHosts = [
        "outlook.office.com", "outlook.office365.com", "outlook.cloud.microsoft",
        "outlook.live.com", "outlook.office365.us", "outlook.office.us",
    ]

    static func isOutlookHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return outlookHosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// Turns an Authorization header value into a bearer header, or nil if it isn't a plain token.
    static func bearer(_ header: String) -> String? {
        let value = header.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if value.lowercased().hasPrefix("bearer ") {
            let token = value.dropFirst(7).trimmingCharacters(in: .whitespaces)
            return token.isEmpty ? nil : "Bearer " + token
        }
        // Some Outlook calls send the bare token; other schemes ("MSAuth1.0 ...") aren't usable.
        return value.contains(" ") ? nil : "Bearer " + value
    }

    static func resource(forAudience audience: String?) -> TokenResource? {
        guard let aud = audience?.lowercased() else { return nil }
        if aud.contains("presence.teams.") { return .presence }
        if aud.contains("graph.microsoft.") || aud.hasPrefix("00000003-0000-0000-c000") { return .graph }
        if aud.contains("outlook.office") || aud.contains("outlook.cloud.microsoft") || aud.hasPrefix("00000002-0000-0ff1-ce00") { return .outlook }
        return nil
    }

    /// `url` is the request Outlook on the web attached `bearer` to.
    static func resource(forRequest url: URL?, bearer: String) -> TokenResource? {
        if let known = resource(forAudience: JWT.audience(bearer)) { return known }
        guard let url, url.scheme == "https" else { return nil }
        if url.host()?.lowercased() == "graph.microsoft.com" { return .graph }
        if url.host()?.lowercased().contains("teams.") == true, url.path().lowercased().contains("/presence/") { return .presence }
        let path = url.path().lowercased()
        if path.contains("/owa/service.svc") || path.contains("/api/v2.0/") || path.contains("/search/api/") { return .outlook }
        return nil
    }
}
