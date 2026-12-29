import Foundation
import GaiaSDK

/// Model and permission choices captured when a new turn is approved.
struct CodingTurnOptions: Sendable {
    let model: String?
    let reasoningEffort: CodeReasoning?
    let allowDebug: Bool
    let permissions: CodeSession.Permissions?
}

protocol CodingTurnClient: Sendable {
    func turn(_ session: CodeSession, prompt: String, options: CodingTurnOptions,
              capabilities: CodeCapabilities, requestId: UUID,
              attachments: [CodeAttachmentFile]) async throws -> CodeSession
    func queue(_ session: CodeSession, prompt: String, model: String?, reasoningEffort: CodeReasoning?,
               capabilities: CodeCapabilities, requestId: UUID,
               attachments: [CodeAttachmentFile]) async throws -> CodeSession
    func steer(_ session: CodeSession, prompt: String, capabilities: CodeCapabilities,
               requestId: UUID) async throws -> CodeSession
    func stop(_ session: CodeSession, requestId: UUID) async throws -> CodeSession
    func detail(id: String) async throws -> CodeSession
}

extension CodeSessionsClient: CodingTurnClient {
    func turn(_ session: CodeSession, prompt: String, options: CodingTurnOptions,
              capabilities: CodeCapabilities, requestId: UUID,
              attachments: [CodeAttachmentFile]) async throws -> CodeSession {
        try await turn(session, prompt: prompt, model: options.model, reasoningEffort: options.reasoningEffort,
                       capabilities: capabilities, allowDebug: options.allowDebug, permissions: options.permissions,
                       requestId: requestId, attachments: attachments)
    }
}
