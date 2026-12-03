import Foundation

/// A tolerant, read-only view over parsed JSON. Response shapes vary by tenant and endpoint
/// version, so lookups never assume a node's type: a missing or mistyped value is just `nil`.
struct JSON {
    let value: Any?

    init(_ value: Any?) { self.value = value is NSNull ? nil : value }

    init(data: Data) throws {
        self.init(try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]))
    }

    subscript(key: String) -> JSON { JSON((value as? [String: Any])?[key]) }

    var exists: Bool { value != nil }
    var array: [JSON] { (value as? [Any])?.map { JSON($0) } ?? [] }
    var bool: Bool? { value as? Bool }
    var double: Double? { (value as? NSNumber)?.doubleValue }

    /// A non-empty string, or nil.
    var string: String? {
        guard let s = value as? String, !s.isEmpty else { return nil }
        return s
    }

    /// Like `string`, with the private-use delimiters Outlook wraps around search matches removed.
    var text: String? {
        guard let s = string else { return nil }
        let cleaned = s.replacingOccurrences(of: "\u{E000}", with: "").replacingOccurrences(of: "\u{E001}", with: "")
        return cleaned.isEmpty ? nil : cleaned
    }
}

/// Reads claims from a bearer token without validating it. Used only to learn when a token
/// expires, which service it is for and whose it is.
enum JWT {
    static func claims(_ bearer: String) -> JSON? {
        let token = bearer.hasPrefix("Bearer ") ? String(bearer.dropFirst(7)) : bearer
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return nil }
        var b64 = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        b64 += String(repeating: "=", count: (4 - b64.count % 4) % 4)
        guard let data = Data(base64Encoded: b64), let json = try? JSON(data: data), json.value is [String: Any] else { return nil }
        return json
    }

    static func expiry(_ bearer: String) -> Date? {
        claims(bearer)?["exp"].double.map { Date(timeIntervalSince1970: $0) }
    }

    static func audience(_ bearer: String) -> String? { claims(bearer)?["aud"].string }

    static func account(_ bearer: String) -> String? {
        guard let c = claims(bearer) else { return nil }
        return c["upn"].string ?? c["preferred_username"].string ?? c["unique_name"].string ?? c["email"].string
    }
}
