import Foundation
import GaiaSDK
import Observation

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
            if oldValue?.sideChat == true && catalog?.sideChat != true { panes = SessionPanes() }
        }
    }
    var items: [CodeSession] = []
    var nextPage: String?
    var selected: String? {
        didSet {
            if selected != oldValue { panes = SessionPanes() }
        }
    }
    private(set) var panes = SessionPanes()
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
        generation = UUID()
        items = []
        catalog = nil
        selected = nil
        nextPage = nil
        creating = false
        filter = ""
        renewalRequired = true
    }

    func load(_ workspace: CodeWorkspaceClient) async {
        if let expiry = workspace.expiration, expiry <= Date() { expire(); return }
        let token = UUID()
        generation = token
        let opening = selected
        do {
            let current = try await workspace.sessions.capabilities()
            guard current.available else { throw NetworkError.httpError(statusCode: 403, message: nil) }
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
            catalog = current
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
