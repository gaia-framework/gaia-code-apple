import Foundation
import GaiaSDK
import Observation

@MainActor @Observable
final class FileEditorViewModel {
    let snapshot: CodeSession
    let file: CodeFile
    var text: String
    private(set) var busy = false
    private(set) var problem: String?
    private(set) var needsRefresh = false

    init(snapshot: CodeSession, file: CodeFile) {
        self.snapshot = snapshot
        self.file = file
        text = file.content
    }

    var dirty: Bool { !file.content.utf8.elementsEqual(text.utf8) }

    func expire() {
        problem = "Pairing expired. Copy unsaved edits before closing, then pair again."
        needsRefresh = true
    }

    func save(using workspace: any FileEditing, scope: EditorDraftScope? = nil) async -> Bool {
        guard !busy && dirty && !needsRefresh else { return false }
        busy = true
        defer { busy = false }
        // The editor stays open during suspension. Never rebase a draft onto
        // a newer task or file just because another client saved meanwhile.
        let current: CodeCapabilities
        do {
            current = try await workspace.capabilities()
            let latest = try await workspace.detail(id: snapshot.id)
            guard scope == nil || scope?.authority == current.draftScope,
                  latest.id == snapshot.id, latest.targetId == snapshot.targetId,
                  current.allowsEditing(latest), latest.version == snapshot.version,
                  latest.review?.revision == snapshot.review?.revision,
                  try await workspace.file(id: snapshot.id, path: file.path).revision == file.revision else {
                problem = "The session or file changed. Nothing was saved. Copy your edits and reopen the latest version."
                needsRefresh = true
                return false
            }
        } catch NetworkError.missingBearerToken, NetworkError.httpError(401, _), NetworkError.apiError(401, _, _) {
            problem = "Pairing expired or revoked. Nothing was saved. Copy your edits before pairing again."
            needsRefresh = true
            return false
        } catch {
            problem = "Couldn’t verify the latest file. Nothing was saved. Check your connection and try again."
            return false
        }
        guard !Task.isCancelled && !needsRefresh else { return false }
        do {
            _ = try await workspace.save(file, content: text, in: snapshot, capabilities: current, requestId: UUID())
            return true
        } catch NetworkError.httpError(409, _), NetworkError.apiError(409, _, _) {
            problem = "Another change arrived while saving. Copy your edits and reopen the latest version."
            needsRefresh = true
        } catch {
            problem = "Save unconfirmed. Copy any unsaved text, then close and compare with the latest version."
            needsRefresh = true
        }
        return false
    }
}
