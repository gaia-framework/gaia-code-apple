/// Synthetic server identities for tests that compare origins or validate API paths.
struct FixtureServer {
    var host = "example.test"
    var scheme = "https"

    var origin: String { "\(scheme)://\(host)" }
    var endpoint: String { "\(origin)/api/v1" }
}
