import Foundation

protocol PeopleSource: AnyObject {
    /// An empty query returns the people you work with most, ranked by Outlook.
    func search(_ query: String, size: Int) async throws -> [Person]
    /// People from your recent meetings, most frequent first.
    func recent(excluding myEmail: String) async throws -> [Person]
    /// `key` is a directory object id, a sign-in name or an email address; "me" for yourself.
    func org(for key: String) async throws -> OrgView
    func photo(for email: String) async -> Data?
    /// Teams status for people, by directory object id. People it can't answer for are left out.
    func presence(for directoryIDs: [String]) async throws -> [String: Presence]
    func reset()
}

struct PersonNotFound: LocalizedError {
    var errorDescription: String? { "That person isn't in your organization's directory." }
}

/// Reads people the same way Outlook on the web's People page does: Outlook's people search
/// (for top people and search), Microsoft Graph (for the org chart) and Outlook's photo service.
final class OutlookPeopleService: PeopleSource {
    private static let userFields = "id,displayName,mail,userPrincipalName,jobTitle,department,officeLocation,companyName,businessPhones,mobilePhone,city,state,country"
    private static let maxManagerLevels = 15
    private static let graph = "https://graph.microsoft.com/v1.0/"

    private let client: M365Client
    private var managers: [String: Task<Person?, Error>] = [:]

    init(client: M365Client) { self.client = client }

    func reset() { managers.removeAll() }

    func search(_ query: String, size: Int) async throws -> [Person] {
        func term(_ field: String, _ value: String) -> [String: Any] { ["Term": [field: value]] }
        let request: [String: Any] = [
            "EntityType": "People",
            "Query": ["QueryString": query],
            "Size": size,
            "Provenances": ["Mailbox", "Directory"],
            "Fields": ["Id", "DisplayName", "EmailAddresses", "PeopleType", "PeopleSubtype", "PersonaId",
                       "PDLItemId", "ADObjectId", "CompanyName", "Department", "OfficeLocation", "JobTitle",
                       "ImAddress", "FeatureData", "GivenName", "Surname", "AdditionalNames", "Alias", "Phones",
                       "PersonId", "MRI", "ExternalDirectoryObjectId", "UserPrincipalName"],
            "Filter": ["And": [
                ["Or": [term("PeopleType", "Person"), term("PeopleType", "Group")]],
                ["Or": [term("PeopleSubtype", "OrganizationUser"), term("PeopleSubtype", "OrganizationContact"),
                        term("PeopleSubtype", "PersonalContact"), term("PeopleSubtype", "PersonalDistributionList")]],
            ]],
        ]
        let body: [String: Any] = [
            "Cvid": UUID().uuidString,
            "EntityRequests": [request],
            "Scenario": ["Name": "owa.react.people"],
            "TextDecorations": "1",
            "TimeZone": "UTC",
            "LogicalId": UUID().uuidString,
        ]
        let json = try await client.json(.outlook, method: "POST", url: "\(client.host)/search/api/v1/suggestions", body: body)
        return Self.parseSuggestions(json)
    }

    static func parseSuggestions(_ json: JSON) -> [Person] {
        var people: [Person] = []
        for group in json["Groups"].array {
            for s in group["Suggestions"].array {
                let first = s["EmailAddresses"].array.first
                let email = first?.text ?? first?["Address"].text ?? s["EmailAddress"].text ?? s["UserPrincipalName"].text
                guard let name = s["DisplayName"].text ?? email else { continue }
                var phones: [String] = []
                for p in s["Phones"].array {
                    if let number = p.text ?? p["Number"].text, !phones.contains(number) { phones.append(number) }
                }
                // Id is "objectId@tenantId".
                let id = s["ExternalDirectoryObjectId"].text ?? s["Id"].text?.split(separator: "@").first.map(String.init)
                people.append(Person(directoryID: id, name: name, email: email, upn: s["UserPrincipalName"].text,
                                     title: s["JobTitle"].text, department: s["Department"].text,
                                     office: s["OfficeLocation"].text, company: s["CompanyName"].text, phones: phones))
            }
        }
        return people
    }

    func recent(excluding myEmail: String) async throws -> [Person] {
        let end = Calendar.current.startOfDay(for: Date()).addingTimeInterval(86_400)
        let start = end.addingTimeInterval(-21 * 86_400)
        let url = "\(client.host)/api/v2.0/me/calendarview?startDateTime=\(OutlookCalendarService.utc(start))&endDateTime=\(OutlookCalendarService.utc(end))&$top=250&$select=Attendees,Organizer"
        return Self.parseRecent(try await client.json(.outlook, url: url), myEmail: myEmail)
    }

    static func parseRecent(_ json: JSON, myEmail: String) -> [Person] {
        var counts: [String: (name: String, email: String, count: Int, order: Int)] = [:]
        for event in json["value"].array {
            // Big meetings say little about who you work with.
            let attendees = event["Attendees"].array
            if attendees.count > 25 { continue }
            for p in attendees.map({ $0["EmailAddress"] }) + [event["Organizer"]["EmailAddress"]] {
                guard let email = p["Address"].text, email.contains("@"),
                      email.caseInsensitiveCompare(myEmail) != .orderedSame else { continue }
                let key = email.lowercased()
                if let existing = counts[key] {
                    counts[key] = (existing.name, existing.email, existing.count + 1, existing.order)
                } else {
                    counts[key] = (p["Name"].text ?? email, email, 1, counts.count)
                }
            }
        }
        return counts.values
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.order < $1.order }
            .prefix(30)
            .map { Person(name: $0.name, email: $0.email) }
    }

    func org(for key: String) async throws -> OrgView {
        guard let person = try await user(key), let id = person.directoryID else { throw PersonNotFound() }
        async let reports = list("users/\(id)/directReports?$select=\(Self.userFields)&$top=100")
        var chain: [Person] = []
        var current = id
        while chain.count < Self.maxManagerLevels {
            guard let boss = try await manager(of: current), let bossID = boss.directoryID,
                  bossID != id, !chain.contains(where: { $0.directoryID == bossID }) else { break }
            chain.insert(boss, at: 0)
            current = bossID
        }
        var peers: [Person] = []
        if let bossID = chain.last?.directoryID {
            peers = try await list("users/\(bossID)/directReports?$select=\(Self.userFields)&$top=100").filter { $0.directoryID != id }
        }
        return OrgView(person: person, managers: chain, peers: Self.sorted(peers), reports: Self.sorted(try await reports))
    }

    private static func sorted(_ people: [Person]) -> [Person] {
        people.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func user(_ key: String) async throws -> Person? {
        let path = key == "me" ? "me" : "users/" + M365Client.escape(key)
        do {
            return Self.user(try await client.json(.graph, url: "\(Self.graph)\(path)?$select=\(Self.userFields)"))
        } catch let error as HTTPError where error.status == 404 && key.contains("@") {
            // Email addresses and sign-in names (UPNs) usually match, but not always.
            let filter = M365Client.escape("mail eq '\(key.replacingOccurrences(of: "'", with: "''"))'")
            return try await list("users?$filter=\(filter)&$select=\(Self.userFields)").first
        }
    }

    private func manager(of id: String) async throws -> Person? {
        if let known = managers[id] { return try await known.value }
        let task = Task { [client] () throws -> Person? in
            do {
                return Self.user(try await client.json(.graph, url: "\(Self.graph)users/\(id)/manager?$select=\(Self.userFields)"))
            } catch let error as HTTPError where error.status == 404 {
                return nil
            }
        }
        managers[id] = task
        do { return try await task.value } catch {
            managers[id] = nil
            throw error
        }
    }

    private func list(_ path: String) async throws -> [Person] {
        var people: [Person] = []
        var url: String? = Self.graph + path
        while let next = url, people.count < 500 {
            let json = try await client.json(.graph, url: next)
            for u in json["value"].array where (u["@odata.type"].string ?? "#microsoft.graph.user") == "#microsoft.graph.user" {
                people.append(Self.user(u))
            }
            url = json["@odata.nextLink"].string
        }
        return people
    }

    static func user(_ u: JSON) -> Person {
        var phones: [String] = []
        for number in u["businessPhones"].array.compactMap(\.text) + [u["mobilePhone"].text].compactMap({ $0 }) where !phones.contains(number) {
            phones.append(number)
        }
        let email = u["mail"].text ?? u["userPrincipalName"].text
        let place = [u["city"].text, u["state"].text, u["country"].text].compactMap { $0 }.joined(separator: ", ")
        return Person(directoryID: u["id"].text, name: u["displayName"].text ?? email ?? "(Unknown)", email: email,
                      upn: u["userPrincipalName"].text, title: u["jobTitle"].text, department: u["department"].text,
                      office: u["officeLocation"].text, company: u["companyName"].text,
                      place: place.isEmpty ? nil : place, phones: phones)
    }

    func presence(for directoryIDs: [String]) async throws -> [String: Presence] {
        guard !directoryIDs.isEmpty else { return [:] }
        let body = directoryIDs.map { ["mri": "8:orgid:\($0)"] }
        let (data, http) = try await client.send(.presence, method: "POST", url: client.tokens.presenceURL, json: body)
        guard (200..<300).contains(http.statusCode) else { throw HTTPError(status: http.statusCode, message: nil) }
        return Self.presence(try JSON(data: data))
    }

    static func presence(_ json: JSON) -> [String: Presence] {
        var result: [String: Presence] = [:]
        for entry in json.array {
            guard let mri = entry["mri"].string, let id = mri.split(separator: ":").last.map({ String($0).lowercased() }) else { continue }
            let presence = entry["presence"]
            guard presence.exists else { continue }
            result[id] = Presence(availability: .init(presence["availability"].string), activity: presence["activity"].string)
        }
        return result
    }

    func photo(for email: String) async -> Data? {
        let address = M365Client.escape(email).replacingOccurrences(of: "%40", with: "@")
        let url = "\(client.host)/PeopleGraphVx/v1.0/people/SMTP:\(address)/fetchResizedPhoto(height=96,width=96,allowResizeUp=true)/$value"
        guard let (data, http) = try? await client.send(.outlook, url: url, headers: ["Accept": "image/*"]),
              (200..<300).contains(http.statusCode),
              (http.value(forHTTPHeaderField: "Content-Type") ?? "").hasPrefix("image/"), !data.isEmpty else { return nil }
        return data
    }
}
