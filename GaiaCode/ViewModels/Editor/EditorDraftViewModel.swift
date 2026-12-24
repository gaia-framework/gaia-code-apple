import Foundation
import Observation

@MainActor @Observable
final class EditorDraftViewModel {
    let scope: EditorDraftScope?
    private let store: EditorDraftStore
    private var previous: UUID?
    private var pending: Task<Void, Never>?
    private(set) var ready = false
    private(set) var saved = false
    private(set) var older: EditorDraft?
    private(set) var warning: String?

    init(scope: EditorDraftScope?, store: EditorDraftStore = .shared) {
        self.scope = scope
        self.store = store
    }

    func restore(into editor: FileEditorViewModel) async {
        guard !ready else { return }
        defer { ready = true }
        guard let scope else {
            warning = "Draft recovery is unavailable for this server."
            return
        }
        do {
            guard let draft = try await store.read(scope) else { return }
            previous = draft.id
            if draft.text.utf8.elementsEqual(editor.file.content.utf8) {
                await remove()
            } else if draft.review == editor.snapshot.review?.revision && draft.revision == editor.file.revision {
                editor.text = draft.text
                saved = true
            } else {
                older = draft
            }
        } catch {
            warning = "Couldn’t unlock the local draft. Copy edits before closing."
        }
    }

    func checkpoint(_ editor: FileEditorViewModel, immediately: Bool = false) {
        guard let scope, ready, older == nil, warning == nil, let review = editor.snapshot.review?.revision else { return }
        saved = false
        let draft = editor.dirty ? EditorDraft(id: UUID(), review: review, revision: editor.file.revision, text: editor.text) : nil
        let prior = pending
        prior?.cancel()
        pending = Task {
            await prior?.value
            if !immediately { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            do {
                try await store.replace(scope, previous: previous, with: draft)
                previous = draft?.id
                saved = draft != nil && !Task.isCancelled
            } catch {
                warning = "Couldn’t protect this draft locally. Copy your edits before closing."
            }
        }
    }

    @discardableResult
    func remove() async -> Bool {
        pending?.cancel()
        await pending?.value
        guard let scope, let previous else { return true }
        do {
            try await store.replace(scope, previous: previous, with: nil)
            self.previous = nil
            older = nil
            saved = false
            return true
        } catch {
            warning = "Couldn’t remove the local draft. Reopen the file to check its latest version."
            return false
        }
    }
}
