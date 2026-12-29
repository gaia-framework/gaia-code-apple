#if DEBUG && os(iOS)
import GaiaSDK
import SwiftUI

/// An in-memory document for editor previews and the UI test runner.
/// Uses the normal protected local draft store without a network account.
@MainActor
private final class PreviewWorkspace: FileEditing {
    let session: CodeSession
    let document: CodeFile
    let access: CodeCapabilities
    var saved: String?

    init() throws {
        let decoder = JSONDecoder()
        session = try decoder.decode(CodeSession.self, from: Data("""
            {"id":"preview","targetId":"preview","title":"Preview","repository":"Example","branch":"main","host":"In memory",
             "model":"fixture","state":"review","version":1,"updatedAt":"2026-01-01T00:00:00Z",
             "review":{"revision":"first","diff":"+Example","truncated":false,"checks":[]}}
            """.utf8))
        document = try decoder.decode(CodeFile.self, from: Data(#"{"path":"Example.swift","revision":"first","content":""}"#.utf8))
        access = try decoder.decode(CodeCapabilities.self, from: Data("""
            {"enabled":true,"version":1,"canCreate":false,"canReview":true,"interactive":true,"draftScope":"preview",
             "targets":[{"id":"preview","name":"Example","host":"In memory","branch":"main"}]}
            """.utf8))
    }

    func capabilities() async throws -> CodeCapabilities { access }
    func detail(id _: String) async throws -> CodeSession { session }
    func file(id _: String, path _: String) async throws -> CodeFile { document }
    func save(_: CodeFile, content: String, in session: CodeSession,
              capabilities _: CodeCapabilities, requestId _: UUID) async throws -> CodeSession {
        saved = content
        return session
    }
}

struct EditorPreview: View {
    @State private var store = try? PreviewWorkspace()
    @State private var result: String?

    private var previewServer: String {
        guard let value = ProcessInfo.processInfo.environment["GAIA_EDITOR_TEST_SCOPE"],
            let scope = UUID(uuidString: value)
        else { return "preview" }
        return "preview-\(scope.uuidString)"
    }

    var body: some View {
        NavigationStack {
            if let result {
                Text(result).accessibilityIdentifier("editor.receipt")
            } else if let store {
                FileEditorView(snapshot: store.session, file: store.document, workspace: store,
                               scope: EditorDraftScope(server: previewServer, access: store.access,
                                                       session: store.session, file: store.document),
                               expiration: nil, back: { result = "Discarded" },
                               close: { result = store.saved })
            } else {
                Text("Preview unavailable")
            }
        }
    }
}
#endif
