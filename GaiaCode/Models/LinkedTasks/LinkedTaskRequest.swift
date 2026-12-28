import Foundation
import GaiaSDK

/// Keep the reviewed snapshot and request ID unchanged for a lost receipt.
struct LinkedTaskRequest: Sendable {
    enum Action: Sendable {
        case checks
        case handoff(prompt: String, model: String)
    }

    let session: CodeSession
    let action: Action
    let reasoningEffort: CodeReasoning?
    let requestID: UUID
    let savedCheck: CodeProjects.LinkedCheck?
    let grouped: Bool

    init?(
        _ session: CodeSession, catalog: CodeCapabilities, action: Action,
        savedCheck: CodeProjects.LinkedCheck? = nil, grouped: Bool = false, reasoningEffort: CodeReasoning? = nil
    ) {
        guard !grouped || savedCheck != nil else { return nil }
        self.grouped = grouped
        guard Self.ready(session, catalog), let target = session.targetId, !target.isEmpty else { return nil }
        self.session = session
        self.savedCheck = savedCheck
        if let savedCheck {
            guard case .checks = action, (grouped ? catalog.checkBatches : catalog.linkedChecks) == true,
                  savedCheck.matches(session),
                  let id = UUID(uuidString: savedCheck.requestId) else { return nil }
            requestID = id
        } else {
            requestID = UUID()
        }
        switch action {
        case .checks:
            guard reasoningEffort == nil, catalog.allows(.rerun, for: session) else { return nil }
            self.reasoningEffort = nil
            self.action = .checks
        case .handoff(let prompt, let model):
            let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            guard Self.models(for: session, catalog: catalog).contains(model),
                  reasoningEffort.map({ catalog.supports($0, for: model) }) ?? true,
                  !trimmed.isEmpty, prompt.utf16.count <= 4_000 else { return nil }
            self.reasoningEffort = reasoningEffort
            self.action = .handoff(prompt: trimmed, model: model)
        }
    }

    private static func ready(_ session: CodeSession, _ catalog: CodeCapabilities) -> Bool {
        catalog.available && catalog.canReview && session.state == "review" && session.version > 0 &&
            session.review?.revision.isEmpty == false && session.queuedPrompt?.isEmpty != false &&
            catalog.targets.contains { !$0.id.isEmpty && $0.id == session.targetId }
    }

    static func models(for session: CodeSession, catalog: CodeCapabilities) -> [String] {
        guard ready(session, catalog), catalog.canCreate, session.routine == nil,
              session.interruptedBase == nil else { return [] }
        let choices = catalog.selectableModels
        if !catalog.selectableTurnModels.isEmpty { return catalog.selectableTurnModels }
        guard !session.model.isEmpty, catalog.models == nil || choices.contains(session.model) else { return [] }
        return [session.model]
    }
}

enum LinkedTaskResult: Sendable {
    case accepted
    case uncertain(LinkedTaskRequest)
    case denied
    case outdated
    case rejected
    case unavailable

    var retry: LinkedTaskRequest? {
        if case .uncertain(let request) = self { return request }
        return nil
    }

    var message: String {
        switch self {
        case .accepted: "Request accepted. Refresh to see progress."
        case .uncertain: "No confirmation. Retry this request or refresh to check progress."
        case .denied: "Task unavailable. Check your access."
        case .outdated: "This task changed. Refresh and review the latest version."
        case .rejected: "Request declined. Refresh before trying again."
        case .unavailable: "Couldn’t load this task. Refresh to try again."
        }
    }

    static func failure(_ error: Error, request: LinkedTaskRequest) -> Self {
        switch error {
        case NetworkError.missingBearerToken, NetworkError.invalidResponse:
            return .denied
        case NetworkError.httpError(let status, _), NetworkError.apiError(let status, _, _):
            switch status {
            case 401, 403, 404: return .denied
            case 409: return .outdated
            case 408, 429, 500...599: return .uncertain(request)
            default: return .rejected
            }
        default: return .uncertain(request)
        }
    }
}
