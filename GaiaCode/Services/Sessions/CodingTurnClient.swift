import Foundation
import GaiaSDK

protocol CodingTurnClient: Sendable {
    func turn(_ session: CodeSession, prompt: String, model: String?, reasoningEffort: CodeReasoning?,
              capabilities: CodeCapabilities?,
              allowDebug: Bool, permissions: CodeSession.Permissions?, requestId: UUID,
              attachments: [CodeAttachmentFile]) async throws -> CodeSession
    func queue(_ session: CodeSession, prompt: String, model: String?, reasoningEffort: CodeReasoning?,
               capabilities: CodeCapabilities, requestId: UUID,
               attachments: [CodeAttachmentFile]) async throws -> CodeSession
    func steer(_ session: CodeSession, prompt: String, capabilities: CodeCapabilities,
               requestId: UUID) async throws -> CodeSession
    func stop(_ session: CodeSession, requestId: UUID) async throws -> CodeSession
    func detail(id: String) async throws -> CodeSession
}

extension CodeSessionsClient: CodingTurnClient {}
