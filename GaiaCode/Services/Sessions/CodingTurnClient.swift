import Foundation
import GaiaSDK

typealias CodingTurnOptions = CodeTurnOptions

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
        // The app requires a catalog for every turn. The SDK also accepts an
        // absent catalog for clients submitting without any overrides.
        try await turn(session, prompt: prompt, options: options,
                       capabilities: Optional(capabilities), requestId: requestId, attachments: attachments)
    }
}
