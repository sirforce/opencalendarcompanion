import Foundation

struct HTTPError: LocalizedError {
    var status: Int
    var message: String?

    var errorDescription: String? {
        if let message { return message }
        switch status {
        case 403: return "Your organization doesn't allow that (403)."
        case 404: return "Not found (404)."
        case 429: return "Microsoft 365 is busy. Try again in a moment (429)."
        default: return "Microsoft 365 returned an error (\(status))."
        }
    }
}

/// Sends requests to Outlook and Microsoft Graph with the signed-in user's token.
final class M365Client {
    typealias Transport = (URLRequest) async throws -> (Data, URLResponse)

    let tokens: any TokenProviding
    private let transport: Transport

    init(tokens: any TokenProviding, transport: Transport? = nil) {
        self.tokens = tokens
        if let transport {
            self.transport = transport
        } else {
            let session = URLSession(configuration: .ephemeral)
            self.transport = { try await session.data(for: $0) }
        }
    }

    var host: String { tokens.host }

    /// Returns the response whatever its status; a 401 is retried once with a fresh token.
    func send(_ resource: TokenResource, method: String = "GET", url: String,
              body: [String: Any]? = nil, json: Any? = nil, headers: [String: String] = [:]) async throws -> (Data, HTTPURLResponse) {
        guard let target = URL(string: url) else { throw URLError(.badURL) }
        var attempt = 0
        while true {
            let token = try await tokens.token(for: resource)
            var request = URLRequest(url: target)
            request.httpMethod = method
            request.setValue(token, forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
            // `json` is for the few services whose request body is a list rather than an object.
            if let payload: Any = body ?? json {
                request.httpBody = try JSONSerialization.data(withJSONObject: payload)
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            let (data, response) = try await transport(request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            if http.statusCode == 401, attempt == 0 {
                tokens.invalidate(resource)
                attempt += 1
                continue
            }
            return (data, http)
        }
    }

    /// Like `send`, but throws on a non-success status and parses the body.
    func json(_ resource: TokenResource, method: String = "GET", url: String,
              body: [String: Any]? = nil, headers: [String: String] = [:]) async throws -> JSON {
        let (data, http) = try await send(resource, method: method, url: url, body: body, headers: headers)
        guard (200..<300).contains(http.statusCode) else {
            let detail = (try? JSON(data: data))?["error"]["message"].string
            throw HTTPError(status: http.statusCode, message: detail.map { "\($0) (\(http.statusCode))" })
        }
        return data.isEmpty ? JSON(nil) : ((try? JSON(data: data)) ?? JSON(nil))
    }

    /// Escapes a value for use as one path segment or query value.
    static func escape(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
