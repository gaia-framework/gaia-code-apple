#if DEBUG
import Foundation

/// In-memory sources for the isolated repository picker. No GitHub or local filesystem access.
struct RepositoryPreview {
    private static let sources = ["example/calendar", "example/widget", "example/mobile"]
    private let disconnected = CommandLine.arguments.contains("--fixture-no-github")
    private var imported: [String: String] = [:]

    var targets: [[String: Any]] {
        imported.keys.sorted().map { name in
            ["id": name, "name": name, "branch": "main", "host": "Managed Docker",
             "githubRepository": name, "githubAccount": true, "accessModes": ["read", "workspace"]]
        }
    }

    private func repository(_ number: Int) -> [String: Any] {
        let name = Self.sources[number]
        var item: [String: Any] = [
            "repository": name, "repositoryId": String(number + 1), "branch": "main", "private": number != 1
        ]
        if let revision = imported[name] {
            item["targetId"] = name
            item["revision"] = revision
            item["updatedAt"] = "2026-06-12T12:00:00Z"
        }
        return item
    }

    func page(_ url: URL) throws -> Data {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        let search = query?.first { $0.name == "q" }?.value ?? ""
        let sources = Self.sources.indices.map(repository)
        let matches = sources.filter { item in
            guard !disconnected, item["targetId"] == nil, let name = item["repository"] as? String else { return false }
            return search.isEmpty || name.localizedCaseInsensitiveContains(search)
        }
        return try JSONSerialization.data(withJSONObject: [
            "connected": !disconnected, "imported": sources.filter { $0["targetId"] != nil },
            "available": matches, "page": 1, "hasMore": false, "limit": 3
        ] as [String: Any])
    }

    mutating func apply(_ body: [String: Any]) throws -> Data {
        guard body.count == 3, let action = body["action"] as? String else { throw URLError(.badServerResponse) }
        if action == "import" {
            guard !disconnected, let name = body["repository"] as? String, imported[name] == nil,
                  let index = Self.sources.firstIndex(of: name), body["repositoryId"] as? String == String(index + 1)
            else { throw URLError(.badServerResponse) }
            imported[name] = String(repeating: "7dcf19b2", count: 5)
        } else {
            guard let name = body["targetId"] as? String, let revision = imported[name],
                  body["revision"] as? String == revision else { throw URLError(.badServerResponse) }
            switch action {
            case "refresh" where !disconnected: imported[name] = String(repeating: "bf4a821c", count: 5)
            case "remove": imported.removeValue(forKey: name)
            default: throw URLError(.badServerResponse)
            }
        }
        return try JSONSerialization.data(withJSONObject: ["ok": true])
    }
}
#endif
