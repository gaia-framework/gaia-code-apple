import XCTest

/// Build the expected link independently of the client being tested.
enum SessionLinkFixture {
    static func native(_ id: String, query: [URLQueryItem] = []) throws -> URL {
        var link = URLComponents()
        link.scheme = "gaia-code"
        link.host = "session"
        link.path = "/\(id)"
        if !query.isEmpty { link.queryItems = query }
        return try XCTUnwrap(link.url)
    }

    static func web(_ id: String) throws -> URL {
        var link = URLComponents()
        link.scheme = "https"
        link.host = "code.example"
        link.path = "/"
        link.queryItems = [URLQueryItem(name: "session", value: id)]
        return try XCTUnwrap(link.url)
    }
}
