import Foundation
import GaiaSDK
import ImageIO
import Observation

protocol SharedBrowserService: Sendable {
    func list() async throws -> CodeBrowserDiscovery
    func open(target: CodeBrowserTarget, address: String?, viewport: CodeBrowserViewport) async throws -> CodeBrowserSession
    func read(_ session: CodeBrowserSession) async throws -> CodeBrowserSession
    func perform(_ action: CodeBrowserAction, in session: CodeBrowserSession,
                 target: CodeBrowserTarget?) async throws -> CodeBrowserSession
    func close(_ session: CodeBrowserSession) async throws
}

extension CodeSharedBrowserClient: SharedBrowserService {}

extension CodeSession {
    var browserWorkspaceReady: Bool { state == "review" && review != nil }
}

/// Keep confirmation scoped to the displayed page without retaining its image.
struct BrowserPageIdentity: Equatable {
    private let sessionID: String
    private let targetID: String
    private let version: Int
    private let controller: String
    private let address: String
    private let tab: CodeBrowserSession.Tab?
    private let event: String?
    private let sharingAllowed: Bool
    private let chromeTabs: [CodeBrowserSession.Tab]
    private let chrome: Bool

    var sharingNotice: String {
        guard chrome else { return "" }
        let subject = chromeTabs.count > 1 ? "All \(chromeTabs.count) selected Chrome tabs stay" : "This Chrome tab stays"
        return "\(subject) shared in the background, even when minimized, until you stop sharing. "
    }

    init(_ page: CodeBrowserSession) {
        sessionID = page.id
        targetID = page.targetId
        version = page.version
        controller = page.controller
        address = page.address
        tab = page.tabs.first(where: \.active)
        event = page.events.last?.id
        sharingAllowed = page.allows("release")
        chrome = page.kind == "chrome"
        chromeTabs = chrome ? page.tabs : []
    }
}

/// The server owns the browser. Hiding a pane cancels reads and drops pixels,
/// but only an explicit Stop closes the task's shared session.
@MainActor @Observable
final class SharedBrowserModel {
    private enum Job: Equatable {
        case discover, open, poll, invoke(CodeBrowserAction), stop
    }

    private(set) var targets = [CodeBrowserTarget]()
    private(set) var session: CodeBrowserSession?
    private(set) var image: CGImage?
    private(set) var zoom: CGFloat = 1
    private(set) var pan = CGSize.zero
    private(set) var busy = false
    private(set) var stale = false
    private(set) var issue: String?
    private(set) var notice: String?
    private(set) var choice: String?
    var workspaceReady = false
    var viewport = CodeBrowserViewport(width: 800, height: 600)
    var address = ""
    var input = ""

    @ObservationIgnored private var service: (any SharedBrowserService)?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var operation: Task<Void, Never>?
    @ObservationIgnored private var timer: Task<Void, Never>?

    var target: CodeBrowserTarget? { targets.first { $0.id == (session?.targetId ?? choice) } }

    var currentPage: BrowserPageIdentity? { stale ? nil : session.map(BrowserPageIdentity.init) }

    func available(_ destination: CodeBrowserTarget) -> Bool {
        destination.kind != "workspace" || workspaceReady
    }

    var canOpen: Bool {
        guard !busy, !stale, let target, available(target), session == nil else { return false }
        return target.initialAddress == nil || target.accepts(address)
    }

    func show(_ service: any SharedBrowserService, workspaceReady: Bool) {
        hide()
        self.service = service
        self.workspaceReady = workspaceReady
        start(.discover)
    }

    func hide() {
        generation = UUID()
        timer?.cancel()
        operation?.cancel()
        service = nil
        busy = false
        stale = true
        clearPage()
        issue = nil
    }

    private func clearPage() {
        resetZoom()
        session = nil
        image = nil
        input = ""
        notice = nil
    }

    func zoomIn() { setZoom(zoom * 2) }

    func resetZoom() { setZoom(1) }

    func setZoom(_ scale: CGFloat) {
        zoom = min(4, max(1, scale))
        if zoom == 1 { pan = .zero }
    }

    func pan(to frame: BrowserFrame, size: CGSize) {
        pan = CGSize(width: frame.bounds.midX - size.width / 2, height: frame.bounds.midY - size.height / 2)
    }

    func select(_ target: CodeBrowserTarget) {
        guard !busy, session == nil, targets.contains(target), available(target) else { return }
        choice = target.id
        issue = nil
        address = target.initialAddress ?? ""
    }

    func permits(_ op: String) -> Bool {
        !busy && !stale && session?.allows(op) == true && (op != "release" || image != nil)
    }

    func giveControl(on page: BrowserPageIdentity) {
        guard currentPage == page, permits("release") else { return }
        start(.invoke(.release))
    }

    func reload() { start(.discover) }

    func open() {
        if canOpen { start(.open) }
    }

    func stop() {
        if permits("close") { start(.stop) }
    }

    func perform(_ action: CodeBrowserAction) {
        guard !stale, session != nil, action != .release else { return }
        start(.invoke(action))
    }

    private func start(_ job: Job) {
        guard let service, !busy else { return }
        timer?.cancel()
        let prior = operation
        prior?.cancel()
        let token = UUID()
        generation = token
        if job != .poll {
            busy = true
            issue = nil
            notice = nil
        }

        operation = Task { [weak self] in
            // Let a cancelled poll unwind before sending an input at its version.
            await prior?.value
            guard !Task.isCancelled, let self, generation == token else { return }
            do {
                try await execute(job, using: service)
            } catch {
                guard !Task.isCancelled, generation == token else { return }
                await recover(error, job: job, using: service)
            }
            guard !Task.isCancelled, generation == token else { return }
            busy = false
            operation = nil
            scheduleRead()
        }
    }

    private func scheduleRead() {
        guard session != nil, !stale else { return }
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(1400)) } catch { return }
            self?.start(.poll)
        }
    }

    private func execute(_ job: Job, using service: any SharedBrowserService) async throws {
        switch job {
        case .discover:
            let catalog = try await service.list()
            try Task.checkCancellation()
            targets = catalog.targets.filter(\.supported)
            if let active = catalog.session {
                try await update(active)
            } else {
                clearPage()
                selectDefaultIfNeeded()
            }
        case .open:
            guard let target, available(target) else { return }
            let path = target.initialAddress == nil ? nil : address
            try await update(service.open(target: target, address: path, viewport: viewport))
        case .poll:
            guard let session else { return }
            try await update(service.read(session))
        case .invoke(let action):
            guard let session else { return }
            try await update(service.perform(action, in: session, target: target))
            if case .input(.text(let sent)) = action, input == sent { input = "" }
        case .stop:
            guard let session else { return }
            try await service.close(session)
            try Task.checkCancellation()
            clearPage()
            if session.kind == "chrome" {
                // A host share is single-use. Only a new discovery can offer this desktop again.
                targets.removeAll { $0.id == session.targetId }
                selectDefaultIfNeeded()
                notice = "Chrome sharing stopped. To reconnect, share tabs again in Chrome."
            } else if session.kind == "computer" {
                notice = "Desktop control returned to the original run."
            } else {
                notice = "Browser stopped."
            }
        }
        stale = false
    }

    private func selectDefaultIfNeeded() {
        guard target == nil else { return }
        choice = targets.first(where: { available($0) })?.id ?? targets.first?.id
        address = target?.initialAddress ?? ""
    }

    private func update(_ snapshot: CodeBrowserSession) async throws {
        try Task.checkCancellation()
        guard session != snapshot else { return }
        let changed = snapshot.id != session?.id || snapshot.controller != session?.controller
            || snapshot.address != session?.address
            || snapshot.tabs.first(where: \.active)?.id != session?.tabs.first(where: \.active)?.id
        if changed || snapshot.viewport != session?.viewport { resetZoom() }
        if changed {
            input = ""
            notice = nil
        }
        if let jpeg = snapshot.jpeg, !jpeg.isEmpty {
            if jpeg != session?.jpeg || image == nil {
                let decoded = await BrowserFrame.decode(jpeg: jpeg)
                try Task.checkCancellation()
                image = decoded
            }
        } else {
            image = nil
        }
        session = snapshot
    }

    private func statusCode(_ error: Error) -> Int? {
        switch error {
        case NetworkError.apiError(let code, _, _), NetworkError.httpError(let code, _): code
        case NetworkError.missingBearerToken, NetworkError.reauthenticationAccountMismatch: 401
        default: nil
        }
    }

    private func recover(_ error: Error, job: Job, using service: any SharedBrowserService) async {
        stale = true
        var status = statusCode(error)
        var discovering = job == .discover
        if job != .discover, status == 409 || status == 404 || status == 410 {
            if status != 409 { clearPage() }
            do {
                try await execute(.discover, using: service)
                notice = status == 409
                    ? "The browser changed. Check the latest view before trying again."
                    : "The previous browser session ended."
                return
            } catch {
                guard !Task.isCancelled else { return }
                discovering = true
                status = statusCode(error)
            }
        }
        if status == 401 || status == 403 {
            clearPage()
            targets = []
            choice = nil
            address = ""
            issue = "Access to this browser is unavailable. Check your pairing and permissions."
        } else if !discovering, status == 400 || status == 422 {
            stale = false
            issue = job == .open
                ? "The browser couldn’t open this page. Check the destination and address."
                : "The page couldn’t accept this input. Check the selected control and try again."
        } else {
            issue = "Couldn’t confirm the browser state. Refresh before interacting."
        }
    }
}
