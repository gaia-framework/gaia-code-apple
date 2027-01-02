import Foundation
import GaiaSDK

@MainActor
protocol SessionAccess: Sendable {
    var isTrusted: Bool { get }
    var hasRenewalInput: Bool { get }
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
        guard let grant = target(id: id) else { return false }
        return grant.interactive != false
    }
}
