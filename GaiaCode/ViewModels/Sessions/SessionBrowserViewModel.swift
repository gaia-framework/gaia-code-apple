import Foundation
import GaiaSDK
import Observation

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
            if id == "@chat" { return catalog.allowsChat }
            if let id { return catalog.target(id: id) != nil }
            return catalog.targets.isEmpty
        }

        func allowed(in catalog: CodeCapabilities) -> Bool {
            if target == Data("@chat".utf8) { return catalog.allowsChat }
            if let target { return catalog.targets.contains { target.elementsEqual($0.id.utf8) } }
            return catalog.targets.isEmpty
        }
    }

    var rememberedSelection: TrustedPairingStore.Selection? {
        guard let catalog, let scope = catalog.draftScope, !scope.isEmpty,
              let selected, let session = item(for: selected), Drafts.permitted(session.targetId, catalog) else { return nil }
        let coding = panes.coding
        let draft = !coding.busy && coding.retry == nil && !coding.media.occupied
            && coding.draft.utf16.count <= CodingTurnModel.limit && CodingTurnModel.allowed(session, catalog)
            ? coding.draft : ""
        return .init(task: selected, authority: Data(scope.utf8),
                     target: session.targetId.map { Data($0.utf8) }, draft: draft)
    }

    /// The last task is a lookup hint, never a grant. Only rehydrate plain unsent text.
    func restore(_ saved: TrustedPairingStore.Selection, item: CodeSession) -> Bool {
        guard let catalog, catalog.available, let scope = catalog.draftScope, !scope.isEmpty,
              selected == nil, !renewalRequired, saved.authority == Data(scope.utf8),
              saved.task.utf8.elementsEqual(item.id.utf8), saved.target == item.targetId.map({ Data($0.utf8) }),
              Drafts.permitted(item.targetId, catalog) else { return false }
        show(item)
        guard !saved.draft.isEmpty, CodingTurnModel.allowed(item, catalog), panes.coding.draft.isEmpty,
              saved.draft.utf16.count <= CodingTurnModel.limit else { return false }
        panes.coding.draft = saved.draft
        return true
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
    var sidebarStale = false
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
                } else if workspace.isTrusted ? workspace.hasRenewalInput : recentlyUsed(now: now) {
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
        sidebarStale = false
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

    /// Recheck the selection after every suspension. A user can move between
    /// older tasks while their details are loading outside the first page.
    func refreshPage(_ page: CodeSessionsClient.Page, generation token: UUID,
                     detail: (String) async throws -> CodeSession) async throws -> Bool {
        guard token == generation, !Task.isCancelled else { return false }
        var list = page.appending(to: [])
        while let id = selected, !list.contains(where: { $0.id == id }) {
            do {
                let row = try await detail(id)
                guard token == generation, !Task.isCancelled else { return false }
                guard selected == id else { continue }
                guard row.id == id else { throw NetworkError.invalidResponse }
                list.append(row)
            } catch {
                guard token == generation, !Task.isCancelled else { return false }
                if Self.unauthenticated(error) { throw error }
                guard selected == id else { continue }
                guard Self.denied(error) else { throw error }
                // A denied detail is a loss of access, not ordinary navigation.
                // Do not suspend its files or cache its draft when deselecting.
                panes.files.invalidate()
                break
            }
        }
        let previous = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        for index in list.indices {
            if let latest = previous[list[index].id], latest.supersedes(list[index]) { list[index] = latest }
        }
        items = list
        nextPage = page.next
        if !list.contains(where: { $0.id == selected }) { selected = nil }
        return true
    }

    func load(_ workspace: CodeWorkspaceClient) async {
        guard !renewalRequired else { return }
        if let expiry = workspace.expiration, expiry <= Date() { expire(); return }
        let token = UUID()
        generation = token
        do {
            let current = try await workspace.sessions.capabilities()
            guard try refreshAccess(current, generation: token) else { return }
            let page = try await workspace.sessions.page()
            guard try await refreshPage(page, generation: token, detail: workspace.sessions.detail(id:))
            else { return }
            if catalog == nil { catalog = current }
            refreshID = token
            failed = false
            sidebarStale = false
            renewalRequired = false
        } catch {
            guard token == generation && !Task.isCancelled else { return }
            handleListError(error)
        }
    }

    func handleListError(_ error: Error, sidebarOnly: Bool = false) {
        if Self.unauthenticated(error) { expire(); return }
        if Self.denied(error) {
            items = []
            nextPage = nil
            selected = nil
            catalog = nil
        } else if sidebarOnly {
            sidebarStale = true
            return
        }
        failed = true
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
