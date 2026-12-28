import Foundation
import GaiaSDK

protocol SideDiscussionClient: Sendable {
    func discussion(id: String) async throws -> CodeDiscussion
    func ask(id: String, question: String, requestId: UUID) async throws -> CodeDiscussion
}

extension CodeSessionsClient: SideDiscussionClient {}
