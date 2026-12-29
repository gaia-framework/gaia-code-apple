import GaiaSDK

protocol LinkedTaskClient: Sendable {
    func capabilities() async throws -> CodeCapabilities
    func projects() async throws -> CodeProjects
    func updateProjects(_ change: CodeProjects.Change, version: Int) async throws -> CodeProjects
    func detail(id: String) async throws -> CodeSession
    func freshness(of session: CodeSession) async throws -> CodeSessionsClient.Freshness
    func submit(_ request: LinkedTaskRequest, catalog: CodeCapabilities) async throws -> CodeSession
}

extension CodeSessionsClient: LinkedTaskClient {
    func submit(_ request: LinkedTaskRequest, catalog: CodeCapabilities) async throws -> CodeSession {
        switch request.action {
        case .checks:
            if let saved = request.savedCheck {
                if request.grouped {
                    return try await rerunBatchCheck(saved, on: request.session, capabilities: catalog)
                }
                return try await rerunLinkedCheck(saved, on: request.session, capabilities: catalog)
            }
            return try await act(.rerun, on: request.session, capabilities: catalog, requestId: request.requestID)
        case .handoff(let prompt, let model):
            // Legacy servers keep the current model when no model is supplied.
            let override = model == request.session.model ? nil : model
            let options = CodeTurnOptions(model: override, reasoningEffort: request.reasoningEffort)
            return try await turn(request.session, prompt: prompt, options: options,
                                  capabilities: catalog, requestId: request.requestID)
        }
    }
}
