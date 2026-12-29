import GaiaSDK

/// A lease is bound to the paired client that opened it. Never move a shell
/// (or an input queue) to the next task, window or pairing.
protocol BrowserPreviewClient: Sendable {
    func capabilities() async throws -> CodeCapabilities
    func detail(id: String) async throws -> CodeSession
    func freshness(of session: CodeSession) async throws -> CodeSessionsClient.Freshness
    func openShell(in session: CodeSession, capabilities: CodeCapabilities, debugOnly: Bool) async throws -> CodeShell
    func readShell(_ lease: CodeShell, sessionID: String) async throws -> CodeShell
    func debug(_ action: CodeDebugger.Action, in shell: CodeShell, sessionID: String) async throws -> CodeShell
    func closeShell(_ lease: CodeShell, sessionID: String) async throws
}

extension CodeWorkspaceClient: BrowserPreviewClient {
    func freshness(of session: CodeSession) async throws -> CodeSessionsClient.Freshness {
        try await sessions.freshness(of: session)
    }
}
