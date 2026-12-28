import Foundation
import GaiaSDK

@MainActor
protocol SessionAccess: Sendable {
    var expiration: Date? { get }
    var renewalDate: Date? { get }
    func renewIfDue() async throws
}

extension CodeWorkspaceClient: SessionAccess {}

extension CodeCapabilities {
    /// A running check temporarily prevents editing without revoking the
    /// target. Do not drop dirty buffers just because the task left review.
    func allowsDocumentTarget(_ session: CodeSession) -> Bool {
        guard available, interactive == true else { return false }
        guard let id = session.targetId else { return targets.isEmpty }
        return !id.isEmpty && targets.contains { $0.id.utf8.elementsEqual(id.utf8) && $0.interactive != false }
    }
}
