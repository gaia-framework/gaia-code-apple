import Foundation
import GaiaCodeReview
import GaiaSDK
import Observation

@MainActor
protocol SessionAccess: Sendable {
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
        return !id.isEmpty && targets.contains { $0.id.utf8.elementsEqual(id.utf8) && $0.interactive != false }
    }
}

// Resizing an iPad can replace the navigation stack with a split view.
// Keep the panes with the selection, outside either navigation hierarchy.
@MainActor @Observable
final class SessionPanes {
    enum Pane { case changes, history, side }
    private(set) var tab = Pane.history
    private var conversation = Pane.history
    var inspecting = false
    let historyWindow = ConversationWindow()
    let discussion: SideDiscussionViewModel
    let coding: CodingTurnModel
    var files = SessionFiles()

    init(discussion: SideDiscussionViewModel? = nil, coding: CodingTurnModel? = nil) {
        self.discussion = discussion ?? SideDiscussionViewModel()
        self.coding = coding ?? CodingTurnModel()
    }

    func showInspector(canDiscuss: Bool) {
        if tab == .changes { select(canDiscuss ? conversation : .history) }
        inspecting = true
    }

    func select(_ pane: Pane) {
        tab = pane
        if pane == .changes { inspecting = false }
        else { conversation = pane }
    }
}

@MainActor @Observable
final class SessionBrowserViewModel {
    let questionDrafts = QuestionDraftStore()

    var catalog: CodeCapabilities? {
        didSet {
            guard let oldValue else { return }
            guard let catalog else { clearDocuments(); return }
            if oldValue.draftScope.map({ Data($0.utf8) }) != catalog.draftScope.map({ Data($0.utf8) }) {
                // Clear both sides of the selection before its observer can
                // save anything from the previous authority into the new one.
                clearDocuments()
                items = []
                selected = nil
                nextPage = nil
                creating = false
                filter = ""
                return
            }
            // A review-only or legacy session need not have a matching target.
            // Drop only grants actually removed from the previous catalog.
            let removed = Set(oldValue.targets.map { Data($0.id.utf8) })
                .subtracting(catalog.targets.map { Data($0.id.utf8) })
            if !removed.isEmpty {
                let activeTarget = selected.flatMap { item(for: $0)?.targetId }
                items.removeAll { row in
                    row.targetId.map { removed.contains(Data($0.utf8)) } == true
                }
                nextPage = nil
                if let activeTarget, removed.contains(Data(activeTarget.utf8)) {
                    panes.files.invalidate()
                    selected = nil
                }
            }
            guard oldValue.interactive != true || catalog.interactive == true else {
                clearDocuments()
                return
            }
            let active = selected.flatMap { item(for: $0) }
            let revoked = !panes.files.tabs.isEmpty && active.map(catalog.allowsDocumentTarget) == false
            if revoked || panes.files.writes.invalidated || !panes.files.retainsAccess(catalog) {
                panes.files.invalidate()
                panes.files = SessionFiles()
            }
            for (id, files) in suspended where !files.retainsAccess(catalog) {
                files.invalidate()
                suspended.removeValue(forKey: id)
            }
            // A refreshed grant takes effect before a second page request can
            // finish. Never bring a draft back after its access was revoked.
            let lostDiscussion = oldValue.sideChat == true && catalog.sideChat != true
            let lostCoding = oldValue.canCreate && !catalog.canCreate
            let lostReview = oldValue.canReview && !catalog.canReview
            if lostDiscussion || lostCoding || lostReview {
                drafts.removeAll()
            } else {
                drafts = drafts.filter { $0.value.allowed(in: catalog) }
            }
            if lostDiscussion || lostCoding || lostReview || active.map({ !Drafts.permitted($0.targetId, catalog) }) == true {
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
            guard selected.map({ Data($0.utf8) }) != oldValue.map({ Data($0.utf8) }) else { return }
            if let oldValue {
                if let item = item(for: oldValue), let catalog, Drafts.permitted(item.targetId, catalog),
                   let draft = Drafts(panes, item: item) {
                    drafts[Data(oldValue.utf8)] = draft
                }
                panes.files.suspend()
                if panes.files.hasWork { suspended[Data(oldValue.utf8)] = panes.files }
            }
            if let selected, let draft = drafts.removeValue(forKey: Data(selected.utf8)),
               let item = item(for: selected), let catalog, draft.allowed(in: catalog),
               draft.target == item.targetId.map({ Data($0.utf8) }) {
                panes = SessionPanes(discussion: draft.discussion, coding: draft.coding)
                panes.select(draft.tab)
            } else {
                panes = SessionPanes()
            }
            if let selected, let files = suspended.removeValue(forKey: Data(selected.utf8)), !files.writes.invalidated {
                panes.files = files
            }
        }
    }
    private(set) var panes = SessionPanes()
    private var suspended = [Data: SessionFiles]()

    private func item(for id: String) -> CodeSession? {
        items.first { $0.id.utf8.elementsEqual(id.utf8) }
    }

    // This cache lives only for the paired workspace. Preserve in-flight
    // receipts and retry keys across Back without retaining view hierarchies.
    private var drafts = [Data: Drafts]()

    @MainActor private struct Drafts {
        let coding: CodingTurnModel
        let discussion: SideDiscussionViewModel
        let target: Data?
        let tab: SessionPanes.Pane

        init?(_ panes: SessionPanes, item: CodeSession) {
            let code = panes.coding
            let ask = panes.discussion
            let pendingCode = !code.draft.isEmpty || code.media.occupied || code.busy || code.retry != nil
            let pendingDiscussion = !ask.draft.isEmpty || ask.sending || ask.unconfirmedDraft != nil
            guard pendingCode || pendingDiscussion else { return nil }

            code.clearUnsubmittedPermissions()
            coding = code
            discussion = ask
            target = item.targetId.map { Data($0.utf8) }
            // Return to an unfinished question, otherwise open Activity.
            tab = panes.tab == .side && pendingDiscussion ? .side : .history
        }

        static func permitted(_ id: String?, _ catalog: CodeCapabilities) -> Bool {
            if let id { return !id.isEmpty && catalog.targets.contains { $0.id.utf8.elementsEqual(id.utf8) } }
            return catalog.targets.isEmpty
        }

        func allowed(in catalog: CodeCapabilities) -> Bool {
            if let target { return catalog.targets.contains { target.elementsEqual($0.id.utf8) } }
            return catalog.targets.isEmpty
        }
    }

    func clearDocuments() {
        drafts.removeAll()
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
    private(set) var renewalUnconfirmed = false
    private(set) var accessTimer = UUID()
    @ObservationIgnored private var waitingForUse = false
    @ObservationIgnored private var lastInteraction = Date()
    var generation = UUID()
    var refreshID = UUID()
    var filter = ""

    var activeTask: Bool {
        guard let selected else { return false }
        return items.contains { $0.id == selected && $0.isActive }
    }

    func recordInteraction(now: Date = Date()) {
        lastInteraction = now
        wakeAccessTimer()
    }

    func wakeAccessTimer() {
        guard waitingForUse else { return }
        waitingForUse = false
        accessTimer = UUID()
    }

    func recentlyUsed(now: Date) -> Bool {
        activeTask || (0...300).contains(now.timeIntervalSince(lastInteraction))
    }

    /// The foreground view owns this task. An idle window sleeps until input or expiry, without a keepalive.
    func watchAccess(_ workspace: some SessionAccess) async {
        waitingForUse = false
        while !Task.isCancelled, !renewalRequired, let expiration = workspace.expiration {
            let now = Date()
            guard expiration > now else { expire(); return }
            var next = expiration
            if let due = workspace.renewalDate {
                if now < due {
                    next = due
                } else if recentlyUsed(now: now) {
                    // A pending renewal cannot extend access by itself. The
                    // child timer is cancelled on reply or scene cancellation.
                    async let _: Void = enforceDeadline(expiration, workspace)
                    do {
                        try await workspace.renewIfDue()
                        guard !Task.isCancelled, !renewalRequired else { return }
                        renewalUnconfirmed = false
                    } catch {
                        guard !Task.isCancelled, !renewalRequired else { return }
                        if Self.unauthenticated(error) { expire(); return }
                        renewalUnconfirmed = true
                    }
                    continue
                } else {
                    waitingForUse = true
                }
            }
            try? await Task.sleep(for: .seconds(min(3600, max(0, next.timeIntervalSinceNow))))
        }
    }

    private func enforceDeadline(_ deadline: Date, _ workspace: some SessionAccess) async {
        try? await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
        guard !Task.isCancelled, !renewalRequired, let current = workspace.expiration, current <= Date() else { return }
        expire()
    }

    var visible: [CodeSession] {
        let query = filter
        guard !query.isEmpty else { return items }
        return items.filter { item in
            item.title.localizedStandardContains(query)
                || item.repository.localizedStandardContains(query)
                || item.branch.localizedStandardContains(query)
                || item.host.localizedStandardContains(query)
                || item.model.localizedStandardContains(query)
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
        waitingForUse = false
        renewalUnconfirmed = false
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
        guard !renewalRequired else { return }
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
