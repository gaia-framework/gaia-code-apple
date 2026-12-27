import Foundation
import GaiaCodeReview
import GaiaSDK
import Observation

protocol CodingTurnClient: Sendable {
    func turn(_ session: CodeSession, prompt: String, model: String?, reasoningEffort: CodeReasoning?,
              capabilities: CodeCapabilities?,
              allowDebug: Bool, permissions: CodeSession.Permissions?, requestId: UUID,
              attachments: [CodeAttachmentFile]) async throws -> CodeSession
    func queue(_ session: CodeSession, prompt: String, model: String?, reasoningEffort: CodeReasoning?,
               capabilities: CodeCapabilities, requestId: UUID,
               attachments: [CodeAttachmentFile]) async throws -> CodeSession
    func steer(_ session: CodeSession, prompt: String, capabilities: CodeCapabilities,
               requestId: UUID) async throws -> CodeSession
    func stop(_ session: CodeSession, requestId: UUID) async throws -> CodeSession
    func detail(id: String) async throws -> CodeSession
}
extension CodeSessionsClient: CodingTurnClient {}

/// One instance per selected session, independent of its read-only discussion.
@MainActor @Observable
final class CodingTurnModel {
    struct Request {
        let session: CodeSession
        let prompt: String
        let model: String?
        let effort: CodeReasoning?
        let permissions: CodeSession.Permissions?
        let debug: Bool
        let id = UUID()
        // Each explicit retry reuses the wire ID but authorizes only one new delivery.
        fileprivate var delivery = UUID()
        var steering = false
        var attachments: [CodeAttachmentFile] = []
        var queued: Bool { !steering && session.canQueue }
    }

    static let limit = 4_000
    var draft = ""
    let media = CodeAttachmentDraft()
    private(set) var historyInsertion: UUID?
    var reasoning = CodeReasoningPreferences()
    private(set) var choice: String?
    private(set) var busy = false
    private(set) var stopping = false
    private(set) var stopFailure: String?
    private(set) var submissionFailure: String?

    var failure: String? { stopFailure ?? submissionFailure }

    private(set) var retry: Request?
    private(set) var receipt: CodeSession?
    private var pendingDelivery: UUID?
    private var debugConsent: Snapshot?
    private var selection: (snapshot: Snapshot, value: CodeSession.Permissions)?
    private(set) var revocationError: String?
    private var blocked: (snapshot: Snapshot, deniedModel: String?)?
    private var stopKey: (snapshot: Snapshot, id: UUID)?

    private struct Snapshot: Equatable {
        let id: Data
        let target: Data?
        let version: Int
        let model: Data
        let attempt: Data?

        init(_ session: CodeSession) {
            id = Data(session.id.utf8)
            target = session.targetId.map { Data($0.utf8) }
            version = session.version
            model = Data(session.model.utf8)
            attempt = session.attempt.map { Data($0.utf8) }
        }
    }

    private static func sameTask(_ lhs: CodeSession, _ rhs: CodeSession) -> Bool {
        lhs.id.utf8.elementsEqual(rhs.id.utf8)
            && lhs.targetId.map { Data($0.utf8) } == rhs.targetId.map { Data($0.utf8) }
    }

    private func current(_ session: CodeSession) -> Bool {
        guard let receipt else { return true }
        return Self.sameTask(session, receipt) && session.version >= receipt.version
    }

    var prompt: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    var length: Int { prompt.utf16.count }

    static func allowed(_ session: CodeSession, _ catalog: CodeCapabilities) -> Bool {
        guard catalog.available, catalog.canCreate, session.version > 0 else { return false }
        guard let target = session.targetId else { return catalog.targets.isEmpty }
        return !target.isEmpty && catalog.targets.contains { $0.id.utf8.elementsEqual(target.utf8) }
    }

    static func routeAvailable(_ session: CodeSession, _ catalog: CodeCapabilities) -> Bool {
        allowed(session, catalog) && (catalog.allowsQueue(session)
            || (session.canContinue && session.queuedPrompt?.isEmpty != false))
    }

    static func composerAvailable(_ session: CodeSession, _ catalog: CodeCapabilities) -> Bool {
        routeAvailable(session, catalog) || catalog.allowsSteer(session)
    }

    enum InsertionResult { case inserted, unavailable, tooLong }

    func acceptsHistory(_ session: CodeSession, catalog: CodeCapabilities) -> Bool {
        !busy && retry == nil && current(session) && Self.composerAvailable(session, catalog)
    }

    /// A history action changes only the local follow-up draft. Recheck the
    /// task and queue at the instant of the tap, including after a refresh.
    func insert(_ action: CodeTurnView.DraftAction, from source: CodeSession,
                into session: CodeSession, catalog: CodeCapabilities) -> InsertionResult {
        guard Self.sameTask(source, session), acceptsHistory(session, catalog: catalog) else { return .unavailable }
        let addition: String
        switch action {
        case .reusePrompt(let text):
            addition = text
        case .quoteReply(let text):
            guard text.utf16.count <= Self.limit else { return .tooLong }
            let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
            addition = "> " + lines.replacingOccurrences(of: "\n", with: "\n> ") + "\n\n"
        }
        return appendToDraft(addition, separator: "\n\n")
    }

    func insertTranscript(_ text: String, from source: CodeSession, into session: CodeSession,
                          catalog: CodeCapabilities) -> InsertionResult {
        guard Self.sameTask(source, session), acceptsHistory(session, catalog: catalog) else { return .unavailable }
        return appendToDraft(text, separator: "\n")
    }

    private func appendToDraft(_ addition: String, separator: String) -> InsertionResult {
        guard addition.utf16.count <= Self.limit else { return .tooLong }
        let updated = prompt.isEmpty ? addition : draft + separator + addition
        guard updated.utf16.count <= Self.limit else { return .tooLong }
        draft = updated
        historyInsertion = UUID()
        return .inserted
    }

    func choose(_ model: String?, for session: CodeSession, catalog: CodeCapabilities) {
        guard !busy, retry == nil, Self.routeAvailable(session, catalog) else { return }
        if let model, !catalog.selectableTurnModels.contains(where: { $0.utf8.elementsEqual(model.utf8) }) { return }
        if let blocked, let denied = blocked.deniedModel, blocked.snapshot == Snapshot(session) {
            let selected = model ?? session.model
            guard !selected.utf8.elementsEqual(denied.utf8),
                  catalog.selectableModels.contains(where: { $0.utf8.elementsEqual(selected.utf8) }) else { return }
            self.blocked = nil
            submissionFailure = nil
        }
        choice = model
        clearDebug()
    }

    func reconcile(_ session: CodeSession, catalog: CodeCapabilities) {
        if let retry, retry.steering, !busy, current(session), Self.sameTask(retry.session, session),
           session.version > retry.session.version,
           session.guidance(for: retry.id)?.prompt.utf8.elementsEqual(retry.prompt.utf8) == true {
            if prompt.utf8.elementsEqual(retry.prompt.utf8) { draft = "" }
            self.retry = nil
            submissionFailure = nil
        }
        // Polling can confirm a lost reply before or after the detail read.
        // Retire only this stop warning, never an unrelated pending delivery.
        if let stopKey, resolvesStop(session, for: stopKey.snapshot) {
            self.stopKey = nil
            stopFailure = nil
        }
        if !debugEnabled(session, catalog) { clearDebug() }
        if let selection, selection.snapshot != Snapshot(session) || selection.value != permissions(session, catalog) {
            self.selection = nil
        }
        if session.permissions?.active != true { revocationError = nil }
        if let blocked, blocked.snapshot.version != session.version {
            self.blocked = nil
            submissionFailure = nil
        }
    }

    func canDebug(_ session: CodeSession, _ catalog: CodeCapabilities) -> Bool {
        guard let target = session.targetId, session.routine == nil, current(session),
              Self.allowed(session, catalog), catalog.allowsAgentDebug(targetId: target, task: session)
        else { return false }
        return catalog.targets.contains { $0.id.utf8.elementsEqual(target.utf8) && $0.agentDebug == true }
    }

    func debugEnabled(_ session: CodeSession, _ catalog: CodeCapabilities) -> Bool {
        guard let debugConsent else { return false }
        return debugConsent == Snapshot(session) && canDebug(session, catalog)
    }

    func setDebug(_ value: Bool, session: CodeSession, catalog: CodeCapabilities) {
        guard !busy, retry == nil else { return }
        debugConsent = value && canDebug(session, catalog) ? Snapshot(session) : nil
    }

    /// Also disarms debug retries. Keep an uncertain request until the user
    /// explicitly keeps the draft, otherwise it could be submitted twice.
    func clearDebug() {
        debugConsent = nil
    }

    func clearUnsubmittedPermissions() {
        clearDebug()
        selection = nil
    }

    func permissions(_ session: CodeSession, _ catalog: CodeCapabilities) -> CodeSession.Permissions {
        guard catalog.sessionPermissions == true, session.routine == nil else { return .init() }
        var value = (selection?.snapshot == Snapshot(session) ? selection?.value : nil) ?? session.permissions ?? .init()
        if !canDebug(session, catalog) { value.debug = false }
        if catalog.approvalTools(for: session.targetId).isEmpty { value.autoApprove = false }
        return value
    }

    func select(_ value: CodeSession.Permissions, session: CodeSession, catalog: CodeCapabilities) {
        guard !busy, retry == nil, session.canContinue, current(session), catalog.sessionPermissions == true else { return }
        selection = (Snapshot(session), value)
        if value.debug { clearDebug() }
    }

    /// Revoking never resends a previous request or decides a pending tool proposal.
    func revoke(_ session: CodeSession, using api: CodeSessionsClient, catalog: CodeCapabilities) async {
        guard !busy, current(session), session.permissions?.active == true else { return }
        busy = true
        defer { busy = false }
        clearDebug()
        selection = nil
        revocationError = nil
        do {
            let updated = try await api.revokePermissions(session, capabilities: catalog)
            guard current(updated) else { throw NetworkError.invalidResponse }
            receipt = updated
        } catch {
            revocationError = "Couldn’t confirm revocation. Check the refreshed session before trying again."
        }
    }

    func modelUnavailable(_ catalog: CodeCapabilities) -> Bool {
        guard let choice else { return false }
        return !catalog.selectableTurnModels.contains { $0.utf8.elementsEqual(choice.utf8) }
    }

    func canSend(_ session: CodeSession, catalog: CodeCapabilities, hasEdits: Bool) -> Bool {
        guard !busy, !hasEdits, retry == nil, blocked?.snapshot.version != session.version,
              current(session), Self.routeAvailable(session, catalog), !modelUnavailable(catalog) else { return false }
        return !prompt.isEmpty && length <= Self.limit
            && media.ready(for: catalog.attachmentKinds(for: choice ?? session.model))
    }

    func canSteer(_ session: CodeSession, catalog: CodeCapabilities, hasEdits: Bool) -> Bool {
        if let blocked, blocked.snapshot == Snapshot(session), blocked.deniedModel == nil { return false }
        return !busy && !hasEdits && retry == nil && current(session) && catalog.allowsSteer(session)
            && media.ready(for: [])
            && !prompt.isEmpty && length <= Self.limit
    }

    func canRetry(_ session: CodeSession, catalog: CodeCapabilities, hasEdits: Bool) -> Bool {
        guard let retry, !busy, !hasEdits, Self.allowed(session, catalog),
              current(session), Self.sameTask(retry.session, session) else { return false }
        if retry.steering {
            return catalog.allowsSteer(session) && Snapshot(session).attempt == Snapshot(retry.session).attempt
        }
        guard !modelUnavailable(catalog), media.ids == retry.attachments.map(\.id),
              media.ready(for: catalog.attachmentKinds(for: retry.model ?? retry.session.model)) else { return false }
        if let previous = retry.permissions, previous.active {
            guard Snapshot(retry.session) == Snapshot(session), permissions(session, catalog) == previous else { return false }
        }
        return !retry.debug || debugEnabled(session, catalog)
    }

    func forgetRetry() {
        guard !busy else { return }
        retry = nil
        clearDebug()
        submissionFailure = nil
    }

    /// Capture the intent before leaving the button action. A follow-up must
    /// never turn into a fresh run if polling advances the session mid-flight.
    func begin(_ session: CodeSession, catalog: CodeCapabilities, hasEdits: Bool, replay: Bool = false,
               steer: Bool = false) -> Request? {
        var request: Request
        if replay {
            guard canRetry(session, catalog: catalog, hasEdits: hasEdits), let retry else { return nil }
            request = retry
            request.delivery = UUID()
        } else if steer {
            guard canSteer(session, catalog: catalog, hasEdits: hasEdits) else { return nil }
            request = Request(session: session, prompt: prompt, model: nil, effort: nil,
                              permissions: nil, debug: false, steering: true)
        } else {
            guard canSend(session, catalog: catalog, hasEdits: hasEdits) else { return nil }
            let effort = reasoning.parameter(for: choice ?? session.model, in: catalog, previous: session)
            let policy = session.canContinue && catalog.sessionPermissions == true ? permissions(session, catalog) : nil
            request = Request(session: session, prompt: prompt, model: choice, effort: effort,
                              permissions: policy, debug: policy?.debug != true && debugEnabled(session, catalog),
                              attachments: media.files)
        }
        pendingDelivery = request.delivery
        busy = true
        submissionFailure = nil
        return request
    }

    func submit(_ request: Request, using api: any CodingTurnClient, catalog: CodeCapabilities) async {
        guard pendingDelivery == request.delivery else { return }
        pendingDelivery = nil
        defer { busy = false }
        // The view can reconcile a newer version or lose access before its Task runs.
        let available = request.steering ? catalog.allowsSteer(request.session)
            : Self.routeAvailable(request.session, catalog) && !modelUnavailable(catalog)
        let kinds = catalog.attachmentKinds(for: request.model ?? request.session.model)
        guard available,
              media.ids == request.attachments.map(\.id),
              media.ready(for: kinds),
              !request.debug || debugEnabled(request.session, catalog),
              request.permissions?.active != true || request.permissions == permissions(request.session, catalog) else {
            clearDebug()
            submissionFailure = "Task or permissions changed. Review the task before sending."
            return
        }
        do {
            let result: CodeSession
            if request.steering {
                result = try await api.steer(request.session, prompt: request.prompt, capabilities: catalog,
                                             requestId: request.id)
            } else if request.queued {
                result = try await api.queue(request.session, prompt: request.prompt, model: request.model,
                                             reasoningEffort: request.effort, capabilities: catalog,
                                             requestId: request.id, attachments: request.attachments)
            } else {
                result = try await api.turn(request.session, prompt: request.prompt, model: request.model,
                                            reasoningEffort: request.effort, capabilities: catalog,
                                            allowDebug: request.debug, permissions: request.permissions,
                                            requestId: request.id, attachments: request.attachments)
            }
            guard Self.sameTask(result, request.session), result.version > request.session.version, current(result) else {
                throw NetworkError.invalidResponse
            }
            receipt = result
            if prompt.utf8.elementsEqual(request.prompt.utf8) { draft = "" }
            retry = nil
            // Guidance never consumes the settings selected for a future follow-up.
            if request.steering { return }
            media.clearIfSubmitted(request.attachments)
            // A confirmed new turn replaces the previous run. Queuing does not.
            if !request.queued {
                stopKey = nil
                stopFailure = nil
            }
            clearDebug()
            choice = nil
            reasoning = CodeReasoningPreferences()
            selection = nil
        } catch let problem as CodeAttachmentError {
            clearDebug()
            retry = nil
            submissionFailure = problem.localizedDescription
        } catch NetworkError.httpError(403, "Model unavailable"), NetworkError.apiError(403, "Model unavailable", _) {
            // The host can remove a model without changing this task's version.
            blocked = (Snapshot(request.session), request.model ?? request.session.model)
            clearDebug()
            retry = nil
            submissionFailure = "This model is unavailable. Choose another model."
        } catch NetworkError.httpError(409, _), NetworkError.apiError(409, _, _) {
            clearDebug()
            retry = nil
            if request.steering {
                submissionFailure = "Not delivered. Review the task before sending your draft again."
                return
            }
            blocked = (Snapshot(request.session), nil)
            submissionFailure = "The session changed. Refresh and review it before sending."
        } catch {
            if EditorTaskWrites.denied(error) {
                clearDebug()
                retry = nil
                blocked = (Snapshot(request.session), nil)
                submissionFailure = "Access changed. Refresh the session."
            } else {
                retry = request
                if request.steering {
                    submissionFailure = "Guidance wasn’t confirmed. Check Activity before retrying."
                } else {
                    submissionFailure = request.queued
                        ? "Queueing wasn’t confirmed. Check Up next before retrying."
                        : "Sending wasn’t confirmed. Check Activity before retrying."
                }
            }
        }
    }

    /// A different attempt or a natural completion makes the old stop request
    /// obsolete. Show the observed state without claiming that we stopped it.
    private func resolvesStop(_ result: CodeSession, for snapshot: Snapshot) -> Bool {
        let next = Snapshot(result)
        guard next.id == snapshot.id, next.target == snapshot.target,
              next.version > snapshot.version else { return false }
        if next.attempt != snapshot.attempt {
            return result.attempt?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                && ["queued", "running", "review", "stopping", "stopped", "failed", "blocked"].contains(result.state)
        }
        return ["stopping", "stopped", "review", "failed", "blocked"].contains(result.state)
    }

    func stop(_ session: CodeSession, using api: any CodingTurnClient, catalog: CodeCapabilities) async {
        guard !busy, current(session), Self.allowed(session, catalog), session.canStop else { return }
        busy = true
        stopping = true
        stopFailure = nil
        defer {
            stopping = false
            busy = false
        }

        let snapshot = Snapshot(session)
        let prior = stopKey?.snapshot == snapshot ? stopKey?.id : nil
        let key = prior ?? UUID()
        stopKey = (snapshot, key)

        do {
            let result = try await api.stop(session, requestId: key)
            guard stopKey?.id == key else { return }

            // A fresh stop acknowledges only this attempt. A replayed key can
            // return the current task after another attempt has already begun.
            let advanced = prior != nil && Snapshot(result).attempt != snapshot.attempt
                && resolvesStop(result, for: snapshot)
            guard result.acknowledgesStop(of: session) || advanced else {
                throw NetworkError.invalidResponse
            }

            stopKey = nil
            receipt = result
        } catch {
            guard stopKey?.id == key else { return }
            guard !EditorTaskWrites.denied(error) else {
                stopFailure = "Access changed. Refresh the session."
                return
            }

            // Never repeat a write to resolve an uncertain network result.
            // The user can explicitly retry if the same run is still active.
            let latest = Task.isCancelled ? nil : try? await api.detail(id: session.id)
            guard stopKey?.id == key else { return }
            if let latest, resolvesStop(latest, for: snapshot) {
                stopKey = nil
                receipt = latest
            } else {
                stopFailure = "Couldn’t verify the stop request. Check the task before trying again."
            }
        }
    }
}
