import Foundation
import GaiaSDK
import Observation

/// All three reads succeeded for this task's current authority. A missing
/// draft scope permits legacy file editing but never local draft recovery.
struct EditorVersion {
    let session: CodeSession
    let file: CodeFile
    let access: CodeCapabilities
    let scope: EditorDraftScope?
}

private func identical(_ lhs: String?, _ rhs: String?) -> Bool {
    switch (lhs, rhs) {
    case (nil, nil): true
    case let (a?, b?): a.utf8.elementsEqual(b.utf8)
    default: false
    }
}

/// One per window and authorized task. A sibling's save can advance the
/// review. Only an unbroken chain of our own receipts proves how it advanced.
@MainActor @Observable
final class EditorTaskWrites {
    private struct Stamp: Hashable {
        let version: Int
        let revision: Data?
        init(_ session: CodeSession) {
            version = session.version
            revision = session.review.map { Data($0.revision.utf8) }
        }
    }

    private struct Authority: Equatable {
        let server: String
        let owner: Data?
        let task: Data
        let target: Data?

        init(server: String, owner: String?, session: CodeSession) {
            self.server = server
            self.owner = owner.map { Data($0.utf8) }
            task = Data(session.id.utf8)
            target = session.targetId.map { Data($0.utf8) }
        }
    }

    private func accepts(_ candidate: Authority) -> Bool {
        guard !invalidated else { return false }
        guard let authority else { return true }
        return authority == candidate && identical(authority.server, candidate.server)
    }

    private var authority: Authority?
    private var successors: [Stamp: Stamp] = [:]
    private(set) var receipt: CodeSession?
    private(set) var invalidated = false
    @ObservationIgnored private var writing = false
    @ObservationIgnored private var queue: [CheckedContinuation<Void, Never>] = []

    func invalidate() {
        invalidated = true
        authority = nil
        successors.removeAll()
        receipt = nil
        let pending = queue
        queue.removeAll()
        for waiter in pending { waiter.resume() }
    }

    // MainActor alone doesn't serialize across the network awaits. Hand the
    // turn directly to the next waiting editor, including after a failed save.
    fileprivate func enter() async {
        if !writing { writing = true; return }
        await withCheckedContinuation { queue.append($0) }
    }

    fileprivate func leave() {
        if queue.isEmpty { writing = false } else { queue.removeFirst().resume() }
    }

    fileprivate func record(_ result: CodeSession, after previous: CodeSession) {
        receipt = result
        if result.version > previous.version, previous.review?.revision.isEmpty == false,
            result.review?.revision.isEmpty == false {
            successors[Stamp(previous)] = Stamp(result)
        }
    }

    fileprivate func follows(_ original: CodeSession, to latest: CodeSession) -> Bool {
        var cursor = Stamp(original)
        while cursor.version < latest.version, let successor = successors[cursor] { cursor = successor }
        return cursor == Stamp(latest)
    }

    static func denied(_ error: Error) -> Bool {
        switch error {
        case NetworkError.missingBearerToken: true
        case NetworkError.httpError(let code, _), NetworkError.apiError(let code, _, _): code == 401 || code == 403
        default: false
        }
    }

    /// Call before exposing an existing draft or loading its file. A revoked
    /// grant is 403. A changed or temporarily non-editable checkout is 409.
    func open(using workspace: any FileEditing, server: String, catalog: CodeCapabilities,
              session: CodeSession, path: String) async throws -> EditorVersion {
        try await read(using: workspace, server: server, catalog: catalog, session: session, path: path, scope: nil)
    }

    fileprivate func read(using workspace: any FileEditing, server: String? = nil, catalog: CodeCapabilities? = nil,
                          session: CodeSession, path: String, scope: EditorDraftScope?) async throws -> EditorVersion {
        let denied = NetworkError.httpError(statusCode: 403, message: nil)
        let changed = NetworkError.httpError(statusCode: 409, message: nil)
        let root = (workspace as? CodeWorkspaceClient)?.apiRoot ?? server ?? scope?.server ?? authority?.server ?? ""
        guard !invalidated, !session.id.isEmpty, !path.isEmpty else { throw denied }
        if let server, !identical(server, root) || server.isEmpty { throw denied }
        if let scope {
            guard identical(scope.server, root), identical(scope.session, session.id),
                  identical(scope.target, session.targetId), identical(scope.path, path) else { throw denied }
        }
        try Task.checkCancellation()
        let access = try await workspace.capabilities()
        let identity = Authority(server: root, owner: access.draftScope, session: session)
        guard accepts(identity), access.available, access.interactive == true else { throw denied }
        if let catalog, !identical(catalog.draftScope, access.draftScope) { throw denied }
        if let scope, !identical(scope.authority, access.draftScope) { throw denied }
        try Task.checkCancellation()
        let latest = try await workspace.detail(id: session.id)
        guard !invalidated, identical(latest.id, session.id),
              identical(latest.targetId, session.targetId) else { throw denied }
        guard latest.state == "review", latest.version >= session.version else { throw changed }
        guard access.allowsEditing(latest) else { throw denied }
        if let target = latest.targetId, !access.targets.contains(where: { identical($0.id, target) }) {
            throw denied
        }
        try Task.checkCancellation()
        if let client = workspace as? CodeWorkspaceClient, access.verifiesWorktree(latest) {
            guard try await client.sessions.freshness(of: latest) == .current else { throw changed }
            try Task.checkCancellation()
            guard accepts(identity) else { throw denied }
        }
        let file = try await workspace.file(id: latest.id, path: path)
        try Task.checkCancellation()
        guard accepts(identity) else { throw denied }
        guard identical(file.path, path), !file.revision.isEmpty,
              latest.version >= (receipt?.version ?? 0) else { throw changed }
        let verified = EditorDraftScope(server: root, access: access, session: latest, file: file)
        if scope != nil && verified == nil { throw changed }
        authority = identity
        return EditorVersion(session: latest, file: file, access: access, scope: verified)
    }
}

@MainActor @Observable
final class FileEditorViewModel {
    private(set) var snapshot: CodeSession
    private(set) var file: CodeFile
    private let writes: EditorTaskWrites
    var text: String {
        didSet { refreshDirty() }
    }
    private(set) var dirty = false
    private(set) var busy = false
    private(set) var problem: String?
    private(set) var needsRefresh = false
    private(set) var accessLost = false
    private(set) var comparison: EditorVersion?
    private(set) var receipt: CodeSession?
    private var confirmedText: String?
    private var uncertainWrite = false

    init(snapshot: CodeSession, file: CodeFile, writes: EditorTaskWrites? = nil) {
        self.snapshot = snapshot
        self.file = file
        self.writes = writes ?? EditorTaskWrites()
        text = file.content
    }

    // Tabs and the composer observe this flag across all open files. Compare
    // bytes only when the buffer or its saved baseline changes.
    private func refreshDirty() {
        let changed = !identical(confirmedText ?? file.content, text)
        if dirty != changed { dirty = changed }
    }

    func expire() {
        problem = "Pairing expired. Pair again before reopening this file."
        needsRefresh = true
        accessLost = true
        comparison = nil
    }

    /// The owning window must also release this editor and its original snapshot.
    func purge() {
        expire()
        confirmedText = nil
        text = ""
        receipt = nil
    }

    private func canRebase(onto latest: EditorVersion) -> Bool {
        writes.follows(snapshot, to: latest.session)
            && identical(latest.file.revision, file.revision)
            && identical(latest.file.content, file.content)
    }

    private func compare(_ latest: EditorVersion) {
        comparison = latest
        problem = "The task or file changed. Compare versions before saving your edits."
        needsRefresh = true
    }

    private func useBase(_ latest: EditorVersion) {
        file = latest.file
        snapshot = latest.session
        needsRefresh = false
        problem = nil
        comparison = nil
        confirmedText = nil
        refreshDirty()
        uncertainWrite = false
    }

    /// The user has compared the displayed versions. Preserve their exact
    /// buffer and require the usual preflight again on the next explicit Save.
    @discardableResult
    func adoptLatest() -> Bool {
        guard !busy, !accessLost, !writes.invalidated, let comparison else { return false }
        useBase(comparison)
        return true
    }

    private func read(_ workspace: any FileEditing, scope: EditorDraftScope?) async -> EditorVersion? {
        do {
            let current = try await writes.read(using: workspace, session: snapshot, path: file.path, scope: scope)
            guard !Task.isCancelled, !accessLost, !writes.invalidated else { return nil }
            return current
        } catch {
            guard !Task.isCancelled, !accessLost else { return nil }
            if EditorTaskWrites.denied(error) { expire(); return nil }
            switch error {
            case NetworkError.httpError(404, _), NetworkError.apiError(404, _, _):
                problem = "This file or task is no longer available. Your edits have been kept."
                needsRefresh = true
            case NetworkError.httpError(409, _), NetworkError.apiError(409, _, _):
                problem = "The task changed or isn’t ready for editing. Check again before saving."
                needsRefresh = true
            default:
                problem = "Couldn’t verify the latest file. Check your connection and try again."
            }
            return nil
        }
    }

    /// Never writes. A lost receipt is resolved only by fresh, authorized
    /// byte-for-byte readback. Otherwise require explicit comparison.
    func reconcile(using workspace: any FileEditing, scope: EditorDraftScope? = nil) async -> Bool {
        guard !busy, !accessLost, !writes.invalidated else { return false }
        busy = true
        comparison = nil
        await writes.enter()
        defer { writes.leave(); busy = false }
        guard !accessLost, let latest = await read(workspace, scope: scope),
              !Task.isCancelled, !accessLost, !writes.invalidated else { return false }
        let knownBase = canRebase(onto: latest)
        if identical(latest.file.content, text), uncertainWrite || confirmedText != nil || knownBase {
            useBase(latest)
            return true
        }
        if !needsRefresh && knownBase { useBase(latest) }
        else { compare(latest) }
        return false
    }

    func save(using workspace: any FileEditing, scope: EditorDraftScope? = nil) async -> Bool {
        guard !busy, dirty, !needsRefresh, !writes.invalidated else { return false }
        busy = true
        await writes.enter()
        defer { writes.leave(); busy = false }
        guard !needsRefresh, let current = await read(workspace, scope: scope),
              !Task.isCancelled, !needsRefresh, !writes.invalidated else { return false }
        guard canRebase(onto: current) else {
            compare(current)
            return false
        }
        useBase(current)
        let submitted = text
        do {
            let result = try await workspace.save(
                file, content: submitted, in: snapshot, capabilities: current.access, requestId: UUID())
            guard !accessLost, !writes.invalidated else { return false }
            guard identical(result.id, snapshot.id), identical(result.targetId, snapshot.targetId),
                  result.version >= snapshot.version else { throw NetworkError.invalidResponse }
            writes.record(result, after: snapshot)
            receipt = result
            snapshot = result
            // The receipt carries no new file digest. Keep this editor read-only
            // during cleanup until its owner reloads the authoritative file.
            confirmedText = submitted
            refreshDirty()
            needsRefresh = true
            return true
        } catch {
            guard !accessLost, !writes.invalidated else { return false }
            if EditorTaskWrites.denied(error) { expire(); return false }
            needsRefresh = true
            switch error {
            case NetworkError.httpError(409, _), NetworkError.apiError(409, _, _):
                problem = "Another change arrived while saving. Compare versions before trying again."
            default:
                uncertainWrite = true
                problem = "Save unconfirmed. Check the latest version before trying again."
            }
            return false
        }
    }
}
