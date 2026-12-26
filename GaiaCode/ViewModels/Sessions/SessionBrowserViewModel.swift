import Foundation
import GaiaSDK
import Observation

extension CodeCapabilities {
    /// A running check temporarily prevents editing without revoking the
    /// target. Do not drop dirty buffers just because the task left review.
    func allowsDocumentTarget(_ session: CodeSession) -> Bool {
        guard available, interactive == true else { return false }
        guard let id = session.targetId else { return targets.isEmpty }
        return !id.isEmpty && targets.contains { $0.id.utf8.elementsEqual(id.utf8) && $0.interactive != false }
    }
}

// Resizing an iPad can replace the navigation stack with a split view.
// Keep the panes with the selection, outside either navigation hierarchy.
@MainActor @Observable
final class SessionPanes {
    enum Pane { case changes, history, side }
    var tab = Pane.changes
    var inspecting = false
    let discussion = SideDiscussionViewModel()
    var files = SessionFiles()

    func showInspector(canDiscuss: Bool) {
        if tab == .changes { tab = canDiscuss ? .side : .history }
        inspecting = true
    }

    func select(_ pane: Pane) {
        tab = pane
        if pane == .changes { inspecting = false }
    }
}

@MainActor @Observable
final class SessionBrowserViewModel {
    var catalog: CodeCapabilities? {
        didSet {
            guard let oldValue else { return }
            guard let catalog, oldValue.draftScope.map({ Data($0.utf8) }) == catalog.draftScope.map({ Data($0.utf8) }),
                  oldValue.interactive != true || catalog.interactive == true else {
                clearDocuments()
                return
            }
            let active = items.first { $0.id == selected }
            let revoked = !panes.files.tabs.isEmpty && active.map(catalog.allowsDocumentTarget) == false
            if revoked || panes.files.writes.invalidated || !panes.files.retainsAccess(catalog) {
                panes.files.invalidate()
                panes.files = SessionFiles()
            }
            for (id, files) in suspended where !files.retainsAccess(catalog) {
                files.invalidate()
                suspended.removeValue(forKey: id)
            }
            if oldValue.sideChat == true && catalog.sideChat != true {
                let files = panes.files
                panes = SessionPanes()
                panes.files = files
            }
        }
    }
    var items: [CodeSession] = []
    var nextPage: String?
    var selected: String? {
        didSet {
            guard selected != oldValue else { return }
            if let oldValue {
                panes.files.suspend()
                if panes.files.hasWork { suspended[Data(oldValue.utf8)] = panes.files }
            }
            panes = SessionPanes()
            if let selected, let files = suspended.removeValue(forKey: Data(selected.utf8)), !files.writes.invalidated {
                panes.files = files
            }
        }
    }
    private(set) var panes = SessionPanes()
    private var suspended = [Data: SessionFiles]()

    func clearDocuments() {
        for files in suspended.values { files.invalidate() }
        suspended.removeAll()
        panes.files.invalidate()
        panes = SessionPanes()
    }

    func flushBeforeDisconnect() async -> Bool {
        for files in Array(suspended.values) + [panes.files] {
            if !(await files.flushBeforeDisconnect()) { return false }
        }
        return true
    }
    var creating = false
    var failed = false
    var renewalRequired = false
    var generation = UUID()
    var refreshID = UUID()
    var filter = ""

    var visible: [CodeSession] {
        items.filter { item in
            filter.isEmpty || [item.title, item.repository, item.branch, item.host, item.model].contains { $0.localizedStandardContains(filter) }
        }
    }

    func show(_ item: CodeSession, first: Bool = false) {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            if item.supersedes(items[index]) {
                items[index] = item
                if selected == item.id { refreshID = UUID() }
            }
            if first { items.insert(items.remove(at: index), at: 0) }
        } else {
            items.insert(item, at: 0)
        }
        selected = item.id
    }

    func update(_ item: CodeSession) {
        guard let index = items.firstIndex(where: { $0.id == item.id }), item.supersedes(items[index]) else { return }
        items[index] = item
    }

    func expire() {
        clearDocuments()
        generation = UUID()
        items = []
        catalog = nil
        selected = nil
        nextPage = nil
        creating = false
        filter = ""
        renewalRequired = true
    }

    /// Apply changes to an existing grant before fetching the session list.
    /// A slow or failed page request must not keep revoked data on screen.
    func refreshAccess(_ current: CodeCapabilities, generation token: UUID) throws -> Bool {
        guard token == generation, !Task.isCancelled else { return false }
        guard current.available else { throw NetworkError.httpError(statusCode: 403, message: nil) }
        if catalog != nil { catalog = current }
        return true
    }

    func load(_ workspace: CodeWorkspaceClient) async {
        if let expiry = workspace.expiration, expiry <= Date() { expire(); return }
        let token = UUID()
        generation = token
        let opening = selected
        do {
            let current = try await workspace.sessions.capabilities()
            guard try refreshAccess(current, generation: token) else { return }
            let page = try await workspace.sessions.page()
            var list = page.appending(to: [])
            if let selected, !list.contains(where: { $0.id == selected }) {
                do { list.append(try await workspace.sessions.detail(id: selected)) }
                catch { if Self.unauthenticated(error) || !Self.denied(error) { throw error } }
            }
            guard token == generation && !Task.isCancelled else { return }
            let previous = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
            for index in list.indices {
                if let latest = previous[list[index].id], latest.supersedes(list[index]) { list[index] = latest }
            }
            items = list
            nextPage = page.next
            if opening == selected && !list.contains(where: { $0.id == selected }) { selected = nil }
            if catalog == nil { catalog = current }
            refreshID = token
            failed = false
            renewalRequired = false
        } catch {
            guard token == generation && !Task.isCancelled else { return }
            if Self.unauthenticated(error) { expire(); return }
            if Self.denied(error) {
                items = []
                nextPage = nil
                selected = nil
                catalog = nil
            }
            failed = true
        }
    }

    private static func unauthenticated(_ error: Error) -> Bool {
        switch error {
        case NetworkError.missingBearerToken, NetworkError.httpError(401, _), NetworkError.apiError(401, _, _): true
        default: false
        }
    }

    private static func denied(_ error: Error) -> Bool {
        switch error {
        case NetworkError.httpError(let code, _), NetworkError.apiError(let code, _, _): [401,403,404].contains(code)
        default: error is CancellationError
        }
    }
}
