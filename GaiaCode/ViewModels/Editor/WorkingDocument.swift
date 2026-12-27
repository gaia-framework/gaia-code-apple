import Foundation
import GaiaSDK
import GaiaCodeReview
import Observation

/// Repository names are byte sequences. Swift String equality merges canonical Unicode equivalents.
struct FilePath: Hashable, Identifiable {
    let value: String
    var id: Data { Data(value.utf8) }
    init(_ value: String) { self.value = value }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.value.utf8.elementsEqual(rhs.value.utf8) }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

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

/// Owned by one session's panes, outside the navigation and inspector layouts.
/// The tab order never changes when selecting an existing tab. Only explicit
/// closing or loss of authority can remove a dirty buffer.
@MainActor @Observable
final class SessionFiles {
    private(set) var tools: [InspectorTab] = [.changes]
    private(set) var selectedTool = InspectorTab.changes

    var selection: InspectorSelection {
        if viewingBrowser { return .browser }
        if let active { return .file(active) }
        return .tool(selectedTool)
    }

    var openTabs: [InspectorSelection] {
        tools.map(InspectorSelection.tool) + tabs.map(InspectorSelection.file) + (preview == nil ? [] : [.browser])
    }

    func select(_ tool: InspectorTab) {
        guard !writes.invalidated else { return }
        if viewingBrowser {
            viewingBrowser = false
            preview?.model.setVisible(false)
        }
        current?.deactivate()
        active = nil
        if !tools.contains(tool) { tools.append(tool) }
        selectedTool = tool
    }

    func closeTool(_ tool: InspectorTab) {
        guard let index = tools.firstIndex(of: tool) else { return }
        tools.remove(at: index)
        if selectedTool == tool {
            if !tools.isEmpty {
                selectedTool = tools[min(index, tools.count - 1)]
            } else if active == nil && !viewingBrowser, let next = recent.first {
                open(next.value)
            } else if active == nil && preview != nil {
                presentBrowser()
            } else if active == nil {
                select(.changes)
            }
        }
    }

    func reconcileTools(_ allowed: [InspectorTab]) {
        tools.removeAll { !allowed.contains($0) }
        // A running turn temporarily removes file access. Keep the working
        // selection so it can return after review, unless another tab is chosen.
        if !allowed.contains(.files), active != nil || viewingBrowser {
            current?.deactivate()
            selectedTool = .changes
            if !tools.contains(.changes) { tools.insert(.changes, at: 0) }
        }
        if !tools.contains(selectedTool) && active == nil {
            selectedTool = tools.first ?? .changes
            if tools.isEmpty { tools.append(.changes) }
        }
    }

    var preview: BrowserTab?
    var viewingBrowser = false

    func presentBrowser() {
        guard preview != nil, !writes.invalidated else { return }
        current?.deactivate()
        viewingBrowser = true
    }

    func closeBrowser() {
        preview?.model.invalidate()
        preview = nil
        viewingBrowser = false
        if active == nil && !tools.contains(selectedTool) { select(.changes) }
    }

    private(set) var tabs = [FilePath]()
    private(set) var recent = [FilePath]()
    private(set) var active: FilePath?
    private var source = Set<FilePath>()
    private var buffers = [FilePath: WorkingDocument]()
    // Hidden while a different task is selected. A fresh authorized open of
    // the exact same path is required before returning any suspended buffer.
    private var suspended = [FilePath: WorkingDocument]()
    private var version: Int?
    private(set) var browser = CodeFileBrowser()
    private(set) var request = UUID()
    private(set) var failed = false
    private(set) var lastSaved: FilePath?
    private var loading = UUID()
    private var requestedReload: FilePath?
    private let draftStore: EditorDraftStore
    let writes = EditorTaskWrites()

    init(draftStore: EditorDraftStore = .shared) {
        self.draftStore = draftStore
    }

    var selected: String? { active?.value }
    var paths: [String] { tabs.map(\.value) }
    var current: WorkingDocument? { active.flatMap { buffers[$0] } }
    var editing: Bool { !viewingBrowser && current?.editing == true }
    var hasWork: Bool {
        buffers.values.contains(where: \.retained) || suspended.values.contains(where: \.retained)
    }

    /// Do not expose suspended contents until load() has rechecked the file grant.
    var pendingEdit: WorkingDocument? {
        if let open = recent.lazy.compactMap({ self.buffers[$0] }).first(where: \.retained) { return open }
        return suspended.values.filter(\.retained).min { $0.model.file.path.utf8.lexicographicallyPrecedes($1.model.file.path.utf8) }
    }

    /// A task that was stopped in another window may no longer allow opening files.
    /// Close only the requested buffer and only after protecting its current contents.
    func keepOnDevice(_ document: WorkingDocument) async -> Bool {
        guard document === pendingEdit, !document.invalidated, !document.busy, !writes.invalidated,
              document.cleanup == nil, !document.closing else { return false }
        document.finishing = true
        defer { document.finishing = false }
        if document.draft.older != nil {
            guard !document.model.dirty else { return false }
        } else {
            guard await document.draft.flush(document.model) else { return false }
        }
        guard !document.invalidated, !writes.invalidated else { return false }
        finish(document, closing: true, saved: false)
        return true
    }
    func document(_ path: FilePath) -> WorkingDocument? { buffers[path] }

    func retainsAccess(_ catalog: CodeCapabilities) -> Bool {
        buffers.values.allSatisfy { catalog.allowsDocumentTarget($0.model.snapshot) }
            && suspended.values.allSatisfy { catalog.allowsDocumentTarget($0.model.snapshot) }
    }

    func prepareBrowser(version: Int) {
        if self.version != version {
            self.version = version
            browser = CodeFileBrowser()
        }
    }

    func title(_ path: FilePath) -> String {
        let parts = path.value.split(separator: "/")
        let peers = tabs.filter { $0 != path }.map { $0.value.split(separator: "/") }
        for count in 1...max(1, parts.count) {
            let label = parts.suffix(count).joined(separator: "/")
            if !peers.contains(where: { $0.suffix(count).joined(separator: "/") == label }) { return label }
        }
        return path.value
    }

    func open(_ path: String?, explicit: Bool = false) {
        guard !writes.invalidated else { return }
        if viewingBrowser {
            viewingBrowser = false
            preview?.model.setVisible(false)
        }
        if path == nil {
            selectedTool = .changes
            if !tools.contains(.changes) { tools.append(.changes) }
        }
        let next = path.map(FilePath.init)
        if next != active { current?.deactivate() }
        if let next {
            if !tabs.contains(next) { tabs.append(next) }
            recent.removeAll { $0 == next }
            recent.insert(next, at: 0)
        }
        let reopening = active == next
        active = next
        if lastSaved != next { lastSaved = nil }
        if explicit || reopening || current == nil { reload() }
        else { loading = UUID(); failed = false }
    }

    func reload() {
        requestedReload = active
        request = UUID()
        loading = UUID()
        failed = false
    }

    func close(_ path: String) {
        let key = FilePath(path)
        if let document = buffers[key] {
            guard !document.busy else { return }
            if document.retained || document.draft.warning != nil && document.draft.scope != nil {
                if active != key || viewingBrowser { open(path) }
                document.closing = true
                return
            }
        }
        remove(key)
    }

    func remove(_ key: FilePath) {
        guard let index = tabs.firstIndex(of: key) else { return }
        buffers.removeValue(forKey: key)?.purge()
        tabs.remove(at: index)
        recent.removeAll { $0 == key }
        source.remove(key)
        if lastSaved == key { lastSaved = nil }
        if active == key {
            let next = index < tabs.count ? tabs[index] : tabs.last
            if viewingBrowser {
                // The active file is the browser's return destination, not the
                // foreground tab. Closing it must not interrupt a live preview.
                active = next
                failed = false
            } else if next == nil, tools.contains(selectedTool) {
                select(selectedTool)
            } else {
                open(next?.value)
            }
        }
    }

    func showsSource(_ path: String) -> Bool { source.contains(FilePath(path)) }
    func showSource(_ show: Bool, for path: String) {
        if show { source.insert(FilePath(path)) } else { source.remove(FilePath(path)) }
    }

    func load(_ key: FilePath, workspace: CodeWorkspaceClient, catalog: CodeCapabilities, session: CodeSession, refreshID: UUID) async {
        guard active == key, !writes.invalidated else { return }
        let token = UUID()
        loading = token
        failed = false
        let existing = buffers[key]
        // Ordinary tab switches are local. A picker reopen, reselect or refresh
        // may revalidate a clean reader. Never swap out a live editor mid-input.
        let explicit = requestedReload == key
        if let existing, existing.retained {
            requestedReload = nil
            // Reselecting an edited path checks its base without writing. An
            // ordinary switch back to a sibling must not touch the network.
            if explicit, existing.model.dirty, !existing.model.needsRefresh,
               existing.draft.older == nil, !existing.busy, existing.cleanup == nil {
                existing.finishing = true
                defer { existing.finishing = false }
                _ = await existing.reconcile(using: workspace)
                if existing.model.accessLost && !existing.invalidated { invalidate() }
            }
            return
        }
        if let existing, !explicit, existing.model.snapshot.version == session.version,
           existing.editing || existing.validatedRefresh == refreshID { return }
        let editing = existing?.editing == true
        let mount = existing?.generation
        func valid() -> Bool {
            !Task.isCancelled && !writes.invalidated && token == loading && active == key
                && existing === buffers[key] && existing?.retained != true && existing?.generation == mount
                && (existing?.editing == true) == editing
        }
        do {
            let fresh = try await writes.open(using: workspace, server: workspace.apiRoot,
                                              catalog: catalog, session: session, path: key.value)
            guard valid() else { return }
            requestedReload = nil
            if let retained = suspended.removeValue(forKey: key), !retained.invalidated {
                if retained.retained {
                    buffers[key] = retained
                    return
                }
                retained.purge()
            }
            if let existing, existing.model.file.revision == fresh.file.revision,
               existing.model.snapshot.version == fresh.session.version,
               existing.model.snapshot.review?.revision == fresh.session.review?.revision,
               existing.model.text.utf8.elementsEqual(fresh.file.content.utf8),
               existing.draft.warning == nil {
                existing.validatedRefresh = refreshID
                return
            }
            let next = WorkingDocument(fresh, writes: writes, store: draftStore)
            await next.draft.restore(into: next.model)
            guard valid(), next.draft.ready else { next.purge(); return }
            next.validatedRefresh = refreshID
            next.editing = editing && next.draft.older == nil
            next.rendered = existing?.rendered ?? false
            next.wrap = existing?.wrap ?? true
            existing?.purge()
            buffers[key] = next
        } catch {
            guard !Task.isCancelled, token == loading, active == key else { return }
            if EditorTaskWrites.denied(error) { invalidate(); return }
            guard valid() else { return }
            buffers.removeValue(forKey: key)?.purge()
            failed = true
        }
    }

    func finish(_ document: WorkingDocument, closing: Bool, saved: Bool) {
        let key = FilePath(document.model.file.path)
        if document === suspended[key] {
            suspended.removeValue(forKey: key)?.purge()
            return
        }
        guard document === buffers[key] else { return }
        if closing { remove(key); return }
        buffers.removeValue(forKey: key)?.purge()
        if key == active {
            lastSaved = saved ? key : nil
            reload()
        }
    }

    func suspend() {
        closeBrowser()
        requestedReload = nil
        loading = UUID()
        current?.deactivate()
        checkpointAll()
        for (key, doc) in buffers {
            if doc.retained { suspended[key] = doc } else { doc.purge() }
        }
        buffers.removeAll()
        tabs = []
        recent = []
        active = nil
        source = []
        lastSaved = nil
        browser = CodeFileBrowser()
        version = nil
    }

    func flushBeforeDisconnect() async -> Bool {
        for doc in Array(buffers.values) + Array(suspended.values) {
            guard !doc.busy else { return false }
            if doc.model.dirty || doc.draft.pendingWrite, !(await doc.draft.flush(doc.model)) { return false }
        }
        return true
    }

    func checkpointAll() {
        for doc in buffers.values where doc.needsCheckpoint {
            doc.draft.checkpoint(doc.model, immediately: true)
        }
    }

    func unloadCleanDocuments() {
        for (key, doc) in buffers where key != active && !doc.retained && !doc.editing {
            buffers.removeValue(forKey: key)?.purge()
        }
    }

    func invalidate() {
        closeBrowser()
        requestedReload = nil
        loading = UUID()
        writes.invalidate()
        for doc in suspended.values { doc.purge() }
        suspended.removeAll()
        for doc in buffers.values { doc.purge() }
        buffers.removeAll()
        tabs = []
        recent = []
        active = nil
        source = []
        lastSaved = nil
        browser = CodeFileBrowser()
    }
}
