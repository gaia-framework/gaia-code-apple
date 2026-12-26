import Foundation
import GaiaSDK
import Observation

/// A lease is bound to the paired client that opened it. Never move a shell
/// (or an input queue) to the next task, window or pairing.
protocol BrowserPreviewClient: Sendable {
    func capabilities() async throws -> CodeCapabilities
    func detail(id: String) async throws -> CodeSession
    func freshness(of session: CodeSession) async throws -> CodeSessionsClient.Freshness
    func openShell(in session: CodeSession, capabilities: CodeCapabilities, debugOnly: Bool) async throws -> CodeShell
    func readShell(_ lease: CodeShell, sessionID: String) async throws -> CodeShell
    func debug(_ action: CodeDebugger.Action, in shell: CodeShell, sessionID: String) async throws -> CodeShell
    func closeShell(_ lease: CodeShell, sessionID: String) async throws
}

extension CodeWorkspaceClient: BrowserPreviewClient {
    func freshness(of session: CodeSession) async throws -> CodeSessionsClient.Freshness {
        try await sessions.freshness(of: session)
    }
}

@MainActor @Observable
final class BrowserPreviewModel {
    typealias Action = CodeDebugger.Action

    private struct Request {
        let client: any BrowserPreviewClient
        let session: CodeSession
        let catalog: CodeCapabilities
        let path: String
    }

    private enum Job: Equatable {
        case open, replace, read, stop, action(Action)
    }

    private(set) var path: String?
    private(set) var lease: CodeShell?
    private(set) var problem: String?
    private(set) var notice: String?
    private(set) var needsConfirmation = false
    private(set) var busy = false
    private(set) var stopping = false
    private(set) var didStop = false
    private(set) var resizing = false
    private(set) var requiresRun = true
    private var visible = false
    private var synchronizing = false
    private var awaitingFrame = false
    var live = false {
        didSet { if oldValue != live { schedulePoll() } }
    }

    @ObservationIgnored private var request: Request?
    @ObservationIgnored private var preparingLaunch = false
    @ObservationIgnored private var queue: [Job] = []
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var poll: Task<Void, Never>?
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var target: CodeBrowserViewport = .legacy
    @ObservationIgnored private var lastActivity = ContinuousClock.now

    var snapshot: CodeDebugger? {
        guard !needsConfirmation, !requiresRun, lease?.debug?.runtime == .browser else { return nil }
        return lease?.debug
    }
    var starting: Bool {
        !requiresRun && !needsConfirmation && problem == nil && !stopping
            && (snapshot == nil || snapshot?.state == .starting)
    }
    private var ready: Bool {
        visible && !synchronizing && !stopping && !needsConfirmation && !requiresRun && problem == nil
    }
    var canInput: Bool { ready && snapshot?.state == .running && lease?.supportsBrowserInput == true }
    var canClick: Bool {
        ready && !resizing && !awaitingFrame && snapshot?.screenshot != nil && allows(.click(x: 0, y: 0))
    }
    var canRefresh: Bool { ready && allows(.capture) }
    var canResume: Bool { ready && allows(.resume) }
    var canRetry: Bool { visible && !busy && problem != nil && lease != nil && !requiresRun }
    var canStop: Bool {
        guard visible, !stopping, !needsConfirmation, let lease else { return false }
        if lease.debug?.state.active == true { return snapshot != nil && allows(.stop) }
        return lease.debugOnly == true && !busy
    }

    private func allows(_ action: Action) -> Bool {
        guard let lease else { return false }
        return action.allowed(in: lease)
    }

    /// The only entry point for running project code. A reappearance, read
    /// or retry never opens a new guest or repeats an unconfirmed start.
    func run(path: String, workspace: any BrowserPreviewClient, session: CodeSession,
             catalog: CodeCapabilities, viewport: CodeBrowserViewport) {
        guard !busy, !needsConfirmation, requiresRun else { return }
        invalidate()
        visible = true
        self.path = path
        guard CodeDebugger.validPath(path), catalog.allowsShell(session),
              session.review?.revision.isEmpty == false else {
            problem = "A saved entry and interactive terminal access are required."
            return
        }
        request = Request(client: workspace, session: session, catalog: catalog, path: path)
        target = viewport
        requiresRun = false
        preparingLaunch = true
        enqueue(.open)
    }

    func confirmReplacement() {
        guard visible, needsConfirmation, !busy else { return }
        needsConfirmation = false
        preparingLaunch = true
        enqueue(.replace)
    }

    func cancelReplacement() {
        guard needsConfirmation else { return }
        needsConfirmation = false
        requiresRun = true
        notice = "The active debugger was left running."
        lease = nil
    }

    func setVisible(_ value: Bool) {
        guard visible != value else { return }
        visible = value
        if !value {
            cancelTimers()
            if !stopping {
                queue.removeAll()
                // A rapid hide/show must not revive an earlier Run or
                // replacement confirmation while a network read is suspended.
                if preparingLaunch {
                    requiresRun = true
                    preparingLaunch = false
                }
            }
        } else if !stopping && !needsConfirmation && !requiresRun, lease != nil {
            retry()
        }
    }

    func invalidate() {
        worker?.cancel()
        worker = nil
        cancelTimers()
        queue.removeAll()
        request = nil
        preparingLaunch = false
        visible = false
        live = false
        path = nil
        lease = nil
        problem = nil
        notice = nil
        needsConfirmation = false
        synchronizing = false
        awaitingFrame = false
        busy = false
        stopping = false
        didStop = false
        requiresRun = true
    }

    func retry() {
        guard visible, lease != nil, !needsConfirmation, !stopping, !requiresRun else { return }
        problem = nil
        synchronizing = true
        if !queue.contains(.read) { enqueue(.read) }
    }

    func stop() {
        guard canStop else { return }
        stopping = true
        cancelTimers()
        queue.removeAll()
        enqueue(.stop)
    }

    func refresh() {
        guard canRefresh, !queue.contains(.action(.capture)) else { return }
        enqueue(.action(.capture))
    }

    func resume() {
        guard canResume else { return }
        synchronizing = true
        enqueue(.action(.resume))
    }

    func click(x: Int, y: Int) {
        let action = Action.click(x: x, y: y)
        guard canClick, allows(action) else { return }
        enqueue(.action(action))
    }

    @discardableResult
    func input(_ value: CodeBrowserInput) -> Bool {
        guard canInput else { return false }
        switch value {
        case .resize: return false // Layout changes must use resize(_:) for debouncing.
        case .text(let string):
            guard let chunks = CodeBrowserInput.textChunks(string) else { return false }
            for chunk in chunks { enqueue(.action(.browserInput(.text(chunk)))) }
        case .scroll(let x, let y, let dx, let dy):
            guard canClick, allows(.browserInput(value)) else { return false }
            if case .action(.browserInput(.scroll(_, _, let a, let b))) = queue.last {
                queue.removeLast()
                if a + dx == 0 && b + dy == 0 { return true }
                enqueue(.action(.browserInput(.scroll(x: x, y: y,
                    deltaX: min(1200, max(-1200, a + dx)), deltaY: min(1200, max(-1200, b + dy))))))
            } else {
                enqueue(.action(.browserInput(value)))
            }
        default:
            guard allows(.browserInput(value)) else { return false }
            enqueue(.action(.browserInput(value)))
        }
        return true
    }

    func resize(_ viewport: CodeBrowserViewport) {
        guard viewport != target else { return }
        target = viewport
        scheduleResize()
    }

    private func scheduleResize() {
        guard canInput, allows(.browserInput(.resize(target))) else { return }
        debounce?.cancel()
        // Discard superseded coordinates. Text, keys and history keep their order.
        queue.removeAll {
            switch $0 {
            case .action(.click), .action(.browserInput(.scroll)), .action(.browserInput(.resize)): true
            default: false
            }
        }
        guard resizing || target != snapshot?.viewport else { return }
        resizing = true
        debounce = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            guard let self else { return }
            self.debounce = nil
            guard self.canInput else { self.resizing = false; return }
            self.enqueue(.action(.browserInput(.resize(self.target))))
        }
    }

    private func cancelTimers() {
        poll?.cancel()
        poll = nil
        debounce?.cancel()
        debounce = nil
        resizing = false
    }

    private func schedulePoll() {
        poll?.cancel()
        guard ready, !busy, let lease, snapshot?.state.active == true else { return }
        let job: Job
        let delay: Duration
        if snapshot?.state == .starting {
            job = .read
            delay = .milliseconds(500)
        } else if live && canRefresh {
            job = .action(.capture)
            delay = .seconds(1)
        } else if let timeout = lease.idleTimeoutSeconds, timeout > 0 {
            job = .read
            delay = .seconds(min(60, max(1, timeout / 2))) - lastActivity.duration(to: .now)
        } else { return }
        poll = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, self.ready, !self.busy else { return }
            self.enqueue(job)
        }
    }

    /// @MainActor does not serialize across awaits. Only this worker issues
    /// requests, always using the receipt from the previous operation.
    private func enqueue(_ job: Job) {
        queue.append(job)
        guard !busy, let request else { return }
        poll?.cancel()
        busy = true
        worker = Task { [weak self] in await self?.drain(request) }
    }

    private func drain(_ request: Request) async {
        while !queue.isEmpty && !Task.isCancelled {
            let job = queue.removeFirst()
            let launching = starting || job == .open || job == .replace
            do {
                try await perform(job, request)
            } catch {
                guard !Task.isCancelled else { return }
                await recover(from: error, after: job, request: request)
            }
            if launching, !Task.isCancelled, requiresRun, let idle = lease,
               idle.debugOnly == true, idle.debug?.state.active != true {
                do {
                    _ = try await Self.releaseIdle(idle, request)
                    try Task.checkCancellation()
                    lease = nil
                } catch {
                    guard !Task.isCancelled else { return }
                    if !expired(error, duringStop: false, reading: true) {
                        notice = nil
                        problem = "Couldn’t release the unused browser session. Choose Stop browser to retry."
                    }
                }
            }
        }
        guard !Task.isCancelled else { return }
        busy = false
        worker = nil
        schedulePoll()
    }

    private func perform(_ job: Job, _ request: Request) async throws {
        let client = request.client
        let id = request.session.id
        switch job {
        case .open, .replace:
            try await launch(request, replacing: job == .replace)
        case .read:
            guard let current = lease, visible else { return }
            let initial = starting || synchronizing
            let latest = try await client.readShell(current, sessionID: id)
            try accept(latest)
            synchronizing = false
            if initial && ready {
                scheduleResize()
                awaitingFrame = canRefresh
                refresh()
            }
        case .stop:
            guard var current = lease else { return }
            if current.debug?.state.active == true {
                guard current.debug?.runtime == .browser else { throw NetworkError.invalidResponse }
                current = try await Task { [current] in
                    try await client.debug(.stop, in: current, sessionID: id)
                }.value
                if !Task.isCancelled { lease = current }
            }
            guard current.debug?.state.active != true else { throw NetworkError.invalidResponse }
            if current.debugOnly == true, try await !Self.releaseIdle(current, request) {
                try Task.checkCancellation()
                fail("The debugger changed. Its session was left open.")
                return
            }
            try Task.checkCancellation()
            finish()
        case .action(let action):
            guard visible, let current = lease, snapshot != nil, action.allowed(in: current) else {
                if case .browserInput(.resize) = action { resizing = false }
                synchronizing = false
                return
            }
            if case .browserInput(.resize(let viewport)) = action, viewport == snapshot?.viewport {
                resizing = false
                return
            }
            let latest = try await client.debug(action, in: current, sessionID: id)
            try accept(latest)
            if action == .resume {
                synchronizing = false
                scheduleResize()
            }
            if action == .capture {
                awaitingFrame = false
                return
            }
            let needsFrame = latest.debug?.screenshot == nil || latest.debug?.screenshot == current.debug?.screenshot
            if case .browserInput(.resize(let viewport)) = action, viewport == target, debounce == nil {
                if snapshot?.viewport != viewport { notice = "The browser kept its previous size." }
                // A size receipt can precede the new screenshot. Even while
                // typing, no click can use the old frame at the new scale.
                awaitingFrame = needsFrame
                resizing = false
            }
            if awaitingFrame || (queue.isEmpty && needsFrame) { refresh() }
        }
    }

    // A receipt for Open or Stop can arrive after its view disappeared.
    // Finish only the exact, idle debug-only lease. A fresh read protects
    // sessions that were taken over by a terminal or another debugger.
    private static func releaseIdle(_ shell: CodeShell, _ request: Request) async throws -> Bool {
        guard shell.debugOnly == true, shell.debug?.state.active != true else { return false }
        return try await Task {
            let id = request.session.id
            let latest = try await request.client.readShell(shell, sessionID: id)
            guard latest.id.utf8.elementsEqual(shell.id.utf8), latest.revision.utf8.elementsEqual(shell.revision.utf8),
                  latest.sequence == shell.sequence, latest.debugOnly == true, latest.debug?.state.active != true
            else { return false }
            try await request.client.closeShell(latest, sessionID: id)
            return true
        }.value
    }

    private func launch(_ request: Request, replacing: Bool) async throws {
        defer { if !Task.isCancelled { preparingLaunch = false } }
        let saved = request.session
        let client = request.client
        let access = try await client.capabilities()
        try Task.checkCancellation()
        guard preparingLaunch && visible else { return }
        guard access.draftScope.map({ Data($0.utf8) }) == request.catalog.draftScope.map({ Data($0.utf8) }),
              access.allowsShell(saved) else { throw NetworkError.httpError(statusCode: 403, message: nil) }
        let latest = try await client.detail(id: saved.id)
        try Task.checkCancellation()
        guard preparingLaunch && visible else { return }
        guard latest.id.utf8.elementsEqual(saved.id.utf8), let targetID = latest.targetId,
              saved.targetId?.utf8.elementsEqual(targetID.utf8) == true,
              access.targets.contains(where: { $0.id.utf8.elementsEqual(targetID.utf8) }),
              access.allowsShell(latest), latest.version >= saved.version,
              let revision = latest.review?.revision, saved.review?.revision.utf8.elementsEqual(revision.utf8) == true
        else { fail("The task changed. Refresh the saved file before running it."); return }
        if access.verifiesWorktree(latest), try await client.freshness(of: latest) != .current {
            try Task.checkCancellation()
            fail("The checkout changed. Refresh the saved file before running it.")
            return
        }
        try Task.checkCancellation()
        guard visible, !requiresRun else { return }
        var current: CodeShell
        if replacing, let previous = lease {
            current = try await client.readShell(previous, sessionID: saved.id)
            try Task.checkCancellation()
            guard current.sequence == previous.sequence, current.debug?.runtime == previous.debug?.runtime,
                  let original = previous.debug, current.debug?.path.utf8.elementsEqual(original.path.utf8) == true,
                  current.debug?.state.active == true else {
                fail("The debugger changed. Check its current state before trying again.")
                return
            }
        } else {
            // Await the receipt even if this pane is invalidated. Otherwise
            // the host may retain a newly opened guest with no UI to end it.
            current = try await Task {
                try await client.openShell(in: latest, capabilities: access, debugOnly: true)
            }.value
            if Task.isCancelled {
                _ = try? await Self.releaseIdle(current, request)
                return
            }
        }
        lease = current
        guard current.revision.utf8.elementsEqual(revision.utf8) else {
            let idle = current.debugOnly == true && current.debug?.state.active != true
            fail(idle ? "The preview used an older revision. Refresh the saved file and try again."
                      : "This terminal uses another revision. End it before running the latest copy.", keepLease: idle)
            return
        }
        guard let adapter = current.debugAdapter(for: .browser), adapter.features.contains("browser"),
              adapter.modes.contains("run"), adapter.supports(request.path) else {
            fail("This host doesn’t support a browser for this entry.", keepLease: true)
            return
        }
        guard visible, !requiresRun else { requiresRun = true; return }
        if current.debug?.state.active == true {
            if let snapshot {
                if !snapshot.path.utf8.elementsEqual(request.path.utf8) {
                    notice = "Showing the running app. Stop it to run another entry."
                }
                scheduleResize()
                awaitingFrame = canRefresh
                refresh()
                return
            }
            guard replacing else { needsConfirmation = true; return }
            current = try await Task { [current] in
                try await client.debug(.stop, in: current, sessionID: saved.id)
            }.value
            if Task.isCancelled {
                _ = try? await Self.releaseIdle(current, request)
                return
            }
            lease = current
        }
        guard visible, !requiresRun else { requiresRun = true; return }
        let start = Action.startBrowser(path: request.path, viewport: current.supportsBrowserViewport ? target : nil)
        guard start.allowed(in: current) else {
            fail("The debugger isn’t ready to start this entry.", keepLease: true)
            return
        }
        preparingLaunch = false
        let opened = try await client.debug(start, in: current, sessionID: saved.id)
        try accept(opened)
        scheduleResize()
        if snapshot?.screenshot == nil { refresh() }
    }

    private func accept(_ latest: CodeShell) throws {
        try Task.checkCancellation()
        lastActivity = .now
        let previous = snapshot
        lease = latest
        guard let snapshot, snapshot.state.active else {
            if latest.debug?.state.active == true {
                fail("Another debugger is active. It was left running.")
            } else {
                fail(latest.debug?.state == .error
                     ? "The app couldn’t run. Check the entry and its dependencies in the debugger."
                     : "The browser session ended. Run the app again to start a new preview.", keepLease: true)
            }
            return
        }
        if let previous, previous.state.active, !snapshot.path.utf8.elementsEqual(previous.path.utf8) {
            fail("The browser entry changed. Reopen the preview to check the running app.")
        }
    }

    private func recover(from error: Error, after job: Job, request: Request) async {
        queue.removeAll()
        cancelTimers()
        synchronizing = false
        stopping = false
        if expired(error, duringStop: job == .stop, reading: job == .read) { return }
        guard let current = lease else {
            fail("Couldn’t connect to the preview. Check the session and try again.")
            return
        }
        problem = "Connection lost. Check the existing preview before continuing."
        guard visible, job != .read else { return }
        // The previous write may have succeeded. Discard the entire pending
        // batch, recover the sequence once, and never replay the input.
        do {
            let latest = try await request.client.readShell(current, sessionID: request.session.id)
            try Task.checkCancellation()
            if job == .stop, latest.debug?.state.active != true, latest.debugOnly != true {
                finish()
                return
            }
            try accept(latest)
            guard !requiresRun else { return }
            if visible && allows(.capture) {
                let captured = try await request.client.debug(.capture, in: latest, sessionID: request.session.id)
                try accept(captured)
                guard !requiresRun else { return }
            }
            awaitingFrame = false
            problem = nil
            notice = "Connection restored. Check the page before repeating any unconfirmed action."
            // A rotation or keyboard change may have been waiting behind the
            // lost input. Apply only the latest layout, never replay the write.
            if job != .action(.browserInput(.resize(target))) { scheduleResize() }
        } catch {
            guard !Task.isCancelled, !expired(error, duringStop: job == .stop) else { return }
            problem = "Couldn’t confirm the last action. Check the preview before trying again."
        }
    }

    private func expired(_ error: Error, duringStop: Bool, reading: Bool = false) -> Bool {
        switch error {
        case NetworkError.missingBearerToken, NetworkError.httpError(401, _), NetworkError.apiError(401, _, _),
             NetworkError.httpError(403, _), NetworkError.apiError(403, _, _):
            fail("Interactive access is no longer available. Check your pairing.")
        case NetworkError.httpError(404, _), NetworkError.apiError(404, _, _),
             NetworkError.httpError(410, _), NetworkError.apiError(410, _, _):
            if duringStop { finish() }
            else { fail("The preview expired. Run the app again to start a new session.") }
        case NetworkError.httpError(409, _) where reading, NetworkError.apiError(409, _, _) where reading:
            fail("The browser session changed. Run the app to check for an existing session.")
        default: return false
        }
        return true
    }

    private func fail(_ message: String, keepLease: Bool = false) {
        cancelTimers()
        queue.removeAll()
        if !keepLease || lease?.debugOnly != true || lease?.debug?.state.active == true { lease = nil }
        problem = message
        requiresRun = true
        stopping = false
        synchronizing = false
        needsConfirmation = false
    }

    private func finish() {
        invalidate()
        didStop = true
    }
}
