import Foundation
import GaiaSDK

/// A fresh pairing must be authorized for the same deployment, owner,
/// grants, target and session before a local draft can be looked up.
struct EditorDraftScope: Encodable, Sendable {
    let server: String
    let authority: String
    let session: String
    let target: String
    let path: String

    init?(server: String, access: CodeCapabilities, session: CodeSession, file: CodeFile) {
        guard !server.isEmpty, access.allowsEditing(session),
              let authority = access.draftScope, !authority.isEmpty,
              let target = session.targetId, !target.isEmpty,
              access.targets.contains(where: { $0.id == target }),
              !session.id.isEmpty, session.review?.revision.isEmpty == false,
              !file.path.isEmpty, !file.revision.isEmpty else { return nil }
        self.server = server
        self.authority = authority
        self.session = session.id
        self.target = target
        self.path = file.path
    }
}

struct EditorDraft: Codable, Sendable {
    let id: UUID
    let review: String
    let revision: String
    let text: String
}
