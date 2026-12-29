import Foundation
import Observation

@MainActor @Observable
final class EditorDraftViewModel {
    private(set) var scope: EditorDraftScope?
    private let store: EditorDraftStore
    private var previous: UUID?
    private var loaded = false
    private var removing = false
    private var invalidated = false
    private var generation = UUID()
    @ObservationIgnored private var pending: Task<Void, Never>?
    private(set) var pendingWrite = false
    private(set) var ready = false
    private(set) var saved = false
    private(set) var older: EditorDraft?
    private(set) var issue: DraftRecoveryIssue?
    private(set) var keychainStatus: Int32?
    var warning: String? { issue?.message }
    var needsUnlock: Bool { issue == .authentication || issue == .locked }

    // Retrying with the same expected draft ID can never resolve a mismatch.
    var cleanupBlocked: Bool { issue == .conflict || issue == .missingDraft }
    var canRetry: Bool { scope != nil && issue != nil && !cleanupBlocked }

    init(scope: EditorDraftScope?, store: EditorDraftStore = .shared) {
        self.scope = scope
        self.store = store
    }

    private func record(_ error: Error?) {
        issue = error.map { DraftRecoveryIssue($0) }
        keychainStatus = nil
        if let error, case DraftKey.Failure.keychain(let status) = error { keychainStatus = status }
        if error != nil { saved = false }
    }

    private func matches(_ editor: FileEditorViewModel) -> Bool {
        guard !invalidated, !editor.accessLost, let scope, let target = editor.snapshot.targetId else { return false }
        return scope.path.utf8.elementsEqual(editor.file.path.utf8)
            && scope.session.utf8.elementsEqual(editor.snapshot.id.utf8)
            && scope.target.utf8.elementsEqual(target.utf8)
    }

    enum RestoreReason { case open, edit, checkpoint }

    func restore(into editor: FileEditorViewModel, reason: RestoreReason = .open) async {
        guard !ready, !invalidated, !removing else { return }
        guard let scope, matches(editor) else {
            record(DraftRecoveryIssue.noScope)
            ready = scope == nil
            return
        }
        let token = UUID()
        generation = token
        do {
            let draft = try await store.read(scope, allowInteraction: reason != .checkpoint)
            guard generation == token, matches(editor), !Task.isCancelled else { return }
            loaded = true
            if reason == .edit, draft == nil {
                try await store.prepareForEditing()
                guard generation == token, matches(editor), !Task.isCancelled else { return }
            }
            ready = true
            record(nil)
            guard let draft else { return }
            previous = draft.id
            // An unlock retry can find a protected draft after the user has
            // started typing. Never silently replace either copy.
            guard draft.review == editor.snapshot.review?.revision, draft.revision == editor.file.revision,
                  !editor.dirty || draft.text.utf8.elementsEqual(editor.text.utf8) else {
                older = draft
                return
            }
            if draft.text.utf8.elementsEqual(editor.file.content.utf8) {
                await remove()
            } else {
                editor.text = draft.text
                saved = true
            }
        } catch {
            guard generation == token, matches(editor), !Task.isCancelled else { return }
            record(error)
            ready = true
        }
    }

    func prepareForEditing(_ editor: FileEditorViewModel) async {
        guard ready, loaded, !removing, !pendingWrite, issue == nil, matches(editor) else { return }
        let token = generation
        do {
            try await store.prepareForEditing()
        } catch {
            guard generation == token, matches(editor), !Task.isCancelled else { return }
            record(error)
        }
    }

    func useOlderDraft(in editor: FileEditorViewModel) {
        guard let older else { return }
        resolveComparison(with: older.text, in: editor)
    }

    func keepCurrentEdits(in editor: FileEditorViewModel) {
        guard editor.dirty else { return }
        resolveComparison(with: editor.text, in: editor)
    }

    private func resolveComparison(with text: String, in editor: FileEditorViewModel) {
        guard ready, !removing, matches(editor), let older, previous == older.id else { return }
        editor.text = text
        self.older = nil
        record(nil)
        checkpoint(editor, immediately: true)
    }

    func checkpoint(_ editor: FileEditorViewModel, immediately: Bool = false) {
        guard ready, loaded, !removing, older == nil, issue == nil, matches(editor),
              let scope, let review = editor.snapshot.review?.revision else { return }
        let next = editor.dirty
            ? EditorDraft(id: UUID(), review: review, revision: editor.file.revision, text: editor.text)
            : nil
        let token = UUID()
        generation = token
        saved = false
        pendingWrite = true
        let prior = pending
        prior?.cancel()
        pending = Task {
            // Even a canceled predecessor may already have committed its CAS.
            // Its returned UUID must become our expected value before we write.
            await prior?.value
            defer {
                if generation == token {
                    pendingWrite = false
                    pending = nil
                }
            }
            if !immediately { try? await Task.sleep(for: .milliseconds(300)) }
            guard generation == token, !Task.isCancelled, matches(editor) else { return }
            do {
                let id = try await store.replace(scope, previous: previous, with: next, keepMatching: true)
                guard !invalidated else { return }
                previous = id
                guard generation == token, matches(editor) else { return }
                saved = next?.text.utf8.elementsEqual(editor.text.utf8) == true
            } catch {
                if generation == token, !Task.isCancelled { record(error) }
            }
        }
    }

    /// Wait for the latest generation, including edits arriving while awaiting
    /// the store. Recheck the on-disk UUID even when the local badge said saved.
    @discardableResult
    func flush(_ editor: FileEditorViewModel) async -> Bool {
        if !ready { await restore(into: editor, reason: .checkpoint) }
        guard ready, loaded, !removing, older == nil, issue == nil, matches(editor),
              editor.snapshot.review?.revision != nil else { return false }
        checkpoint(editor, immediately: true)
        while !removing, let pending { await pending.value }
        return !Task.isCancelled && !removing && matches(editor) && issue == nil && older == nil
            && (editor.dirty ? saved : previous == nil)
    }

    /// Only an explicit Keep action may ask for authentication while closing.
    /// Retry may discover another draft that needs comparison before we leave.
    func keepDraft(_ editor: FileEditorViewModel) async -> Bool {
        guard editor.dirty else { return false }
        guard needsUnlock else { return await flush(editor) }
        await retry(editor)
        return saved && issue == nil && older == nil && matches(editor) && !Task.isCancelled
    }

    func retry(_ editor: FileEditorViewModel) async {
        guard !removing, matches(editor), !pendingWrite else { return }
        if !loaded {
            ready = false
            await restore(into: editor, reason: .edit)
            guard loaded, ready else { return }
        } else if older == nil {
            record(nil)
            await prepareForEditing(editor)
        }
        guard older == nil, issue == nil else { return }
        await flush(editor)
    }

    @discardableResult
    func remove(allowInteraction: Bool = false) async -> Bool {
        guard !invalidated, !removing else { return false }
        guard let scope else { return true }
        // If an earlier read failed, a nil expected UUID can only match an
        // absent record. Retry can confirm absence but never delete unseen text.
        removing = true
        generation = UUID()
        defer { removing = false }
        pending?.cancel()
        await pending?.value
        pending = nil
        pendingWrite = false
        guard !invalidated else { return false }
        do {
            try await store.replace(scope, previous: previous, with: nil, allowInteraction: allowInteraction)
            guard !invalidated else { return false }
            previous = nil
            older = nil
            saved = false
            record(nil)
            return true
        } catch {
            if !invalidated { record(error) }
            return false
        }
    }

    func invalidate() {
        generation = UUID()
        invalidated = true
        pending?.cancel()
        pending = nil
        pendingWrite = false
        previous = nil
        scope = nil
        older = nil
        ready = false
        saved = false
        record(nil)
    }
}
