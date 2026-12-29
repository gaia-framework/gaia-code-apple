import GaiaSDK

protocol SharedBrowserService: Sendable {
    func list() async throws -> CodeBrowserDiscovery
    func open(target: CodeBrowserTarget, address: String?, viewport: CodeBrowserViewport) async throws -> CodeBrowserSession
    func read(_ session: CodeBrowserSession) async throws -> CodeBrowserSession
    func perform(_ action: CodeBrowserAction, in session: CodeBrowserSession,
                 target: CodeBrowserTarget?) async throws -> CodeBrowserSession
    func close(_ session: CodeBrowserSession) async throws
}

extension CodeSharedBrowserClient: SharedBrowserService {}
