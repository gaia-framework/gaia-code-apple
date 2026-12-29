import Foundation
import GaiaSDK
import Observation

@MainActor @Observable
final class WorkingDocument: Identifiable {
    let id = UUID()
    let model: FileEditorViewModel
    let draft: EditorDraftViewModel
    let native = SourceEditorState()
    private(set) var generation = UUID()
    private(set) var invalidated = false
    var validatedRefresh: UUID?
    var editing = false
    var rendered = false
    var wrap = true
    var closing = false
    var saving = false
    var finishing = false
    var cleanup: Cleanup?
    enum Cleanup { case saved, discarded }

    init(_ opened: EditorVersion, writes: EditorTaskWrites, store: EditorDraftStore = .shared) {
        model = FileEditorViewModel(snapshot: opened.session, file: opened.file, writes: writes)
        draft = EditorDraftViewModel(scope: opened.scope, store: store)
    }

    var hasEdits: Bool { model.dirty || draft.older != nil }
    var canSaveOnClose: Bool {
        cleanup == nil && model.dirty && !model.needsRefresh && draft.older == nil
    }

    // Keeping a clean buffer with an older draft only closes the tab. Two
    // different sets of edits require an explicit comparison first.
    var canKeepOnDevice: Bool {
        guard cleanup == nil, !invalidated else { return false }
        if draft.older != nil { return !model.dirty }
        return draft.issue == nil || (model.dirty && draft.needsUnlock)
    }

    var needsCheckpoint: Bool {
        !busy && cleanup == nil && (draft.pendingWrite || model.dirty && !draft.saved)
    }
    var busy: Bool { finishing || model.busy }
    var retained: Bool { hasEdits || busy || cleanup != nil || draft.pendingWrite }
    var status: String? {
        if saving { return "Saving to task" }
        if model.busy { return "Checking task…" }
        if cleanup == .saved { return "Saved to the task. Local draft cleanup failed." }
        if draft.older != nil || model.needsRefresh { return "Review changes" }
        if draft.warning != nil { return "Recovery unavailable" }
        if draft.saved { return "Draft saved on this device" }
        if model.dirty { return "Unsaved edits" }
        return nil
    }

    /// Revalidation may hold the task queue through several network reads.
    /// Drain pending edits first, even if the view disappears during the check.
    func reconcile(using workspace: any FileEditing) async -> Bool {
        guard !invalidated, !model.busy, cleanup == nil else { return false }
        if draft.pendingWrite || (model.dirty && !draft.saved) {
            await draft.flush(model)
        }
        guard !invalidated, !Task.isCancelled else { return false }
        return await model.reconcile(using: workspace, scope: draft.scope)
    }

    func deactivate() {
        generation = UUID()
        native.deactivate()
        closing = false
        if needsCheckpoint { draft.checkpoint(model, immediately: true) }
    }

    func purge() {
        invalidated = true
        generation = UUID()
        native.invalidate()
        draft.invalidate()
        model.purge()
    }
}
