import Foundation
import GaiaSDK
import Observation

/// One installation owns one saved identity. Windows keep separate navigation and
/// temporary sessions, but never race to prove the same device or rotate its key.
@MainActor @Observable
final class TrustedPairing {
    enum EnrollmentFailure: Error { case needsNewCode }
    enum State: Equatable {
        case loading, disconnected, pending, connected, idle, offline, locked, storage, removed, unavailable, deleting
    }

    static let shared = TrustedPairing()
    private let store: TrustedPairingStore
    private(set) var state = State.loading
    private(set) var saved: TrustedPairingStore.Saved?
    private(set) var workspace: CodeWorkspaceClient?
    private(set) var verificationRequired = false
    private(set) var removalPending = false
    private(set) var deletionFailed = false
    private(set) var generation = UUID()
    @ObservationIgnored private var foreground = Set<UUID>()
    @ObservationIgnored private var restoring: Task<Void, Never>?
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var delivering = false
    @ObservationIgnored private var removalRetry: Task<Void, Never>?
    @ObservationIgnored private var rejectedAt: Date?
    @ObservationIgnored private var lastInput = Date.distantPast
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var temporary: CodeWorkspaceClient?
    @ObservationIgnored private var enrolling = false
    @ObservationIgnored private var selectionTask: Task<Void, Never>?

    init(store: TrustedPairingStore = TrustedPairingStore()) { self.store = store }

    var canEnroll: Bool { state == .disconnected && saved == nil && !enrolling }

    func noteForegroundInteraction(now: Date = Date()) {
        lastInput = now
        workspace?.noteForegroundInteraction()
    }

    func recentlyInteracted(now: Date = Date()) -> Bool {
        (0...30).contains(now.timeIntervalSince(lastInput))
    }

    func activate(_ id: UUID) {
        foreground.insert(id)
        noteForegroundInteraction()
        Task { await deliverRemovals() }
        guard !deletionFailed else { return }
        if state == .loading || state == .idle || state == .offline || state == .locked || state == .storage || state == .pending
            || (workspace?.expiration ?? .distantFuture) <= Date() {
            reconnect()
        }
    }

    func deactivate(_ id: UUID) {
        foreground.remove(id)
        guard foreground.isEmpty else { return }
        retry?.cancel()
        removalRetry?.cancel()
        retry = nil
        if restoring != nil {
            restoring?.cancel()
            restoring = nil
            generation = UUID()
            state = .loading
        }
    }

    func enroll(_ temporary: CodeWorkspaceClient, label: String, platform: String) async throws {
        guard canEnroll, let endpoint = URL(string: temporary.apiRoot) else { throw TrustedPairingStore.Failure.replaced }
        enrolling = true
        defer { enrolling = false }
        let key = try TrustedPairingStore.SigningKey()
        let enrollment = try await temporary.enrollDevice(publicKey: key.publicKey, platform: platform, label: label)
        do {
            saved = try await store.register(endpoint: endpoint, label: label, key: key, enrollment: enrollment)
        } catch {
            // Cancel a pending approval even if the Keychain failed after exchange.
            if let identity = try? CodeDevice(endpoint: endpoint, id: enrollment.id, sign: { try key.signature($0) }),
               let removal = try? await identity.removal() { try? await removal.deliver() }
            temporary.invalidateLocally()
            throw EnrollmentFailure.needsNewCode
        }
        self.temporary = temporary
        generation = UUID()
        state = .pending
    }

    func reconnect(fromInput: Bool = true) {
        guard restoring == nil, !enrolling, !deletionFailed, state != .deleting, !foreground.isEmpty else { return }
        if fromInput { lastInput = .now }
        retry?.cancel()
        retry = nil
        selectionTask?.cancel()
        workspace?.invalidateLocally()
        workspace = nil
        verificationRequired = false
        state = .loading
        let request = UUID()
        generation = request
        restoring = Task { await restore(request) }
    }

    private func restore(_ request: UUID) async {
        defer { if request == generation { restoring = nil } }
        do {
            let entry = try await store.current()
            guard generation == request, !Task.isCancelled else { return }
            saved = entry
            guard let entry else { state = .disconnected; return }
            let device = try await store.identity(entry)
            let result = try await CodeWorkspaceClient.resume(device: device) { [weak self] event in
                Task { @MainActor in self?.receive(event, request: request) }
            }
            guard generation == request, !Task.isCancelled else { result.invalidateLocally(); return }
            let approved = try await store.approved(id: entry.id)
            guard generation == request, !Task.isCancelled else { result.invalidateLocally(); return }
            saved = approved
            temporary?.invalidateLocally()
            temporary = nil
            workspace = result
            failures = 0
            state = .connected
        } catch {
            guard generation == request, !Task.isCancelled else { return }
            switch error {
            case CodeDeviceError.pending: state = .pending
            case CodeDeviceError.revoked: await forget(revoked: true)
            case CodeDeviceError.unavailable: state = .unavailable
            case TrustedPairingStore.Failure.locked: state = .locked
            case is TrustedPairingStore.Failure: state = .storage
            case NetworkError.invalidResponse, NetworkError.invalidURL, NetworkError.decodingFailed:
                state = .unavailable
            default: state = .offline
            }
            if state == .offline || state == .locked { scheduleRetry(request) }
        }
    }

    private func scheduleRetry(_ request: UUID) {
        failures = min(6, failures + 1)
        let delay = min(60, (1 << failures)) + Int.random(in: 0...2)
        retry = Task {
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard generation == request, !foreground.isEmpty, recentlyInteracted() else { return }
            reconnect(fromInput: false)
        }
    }

    private func receive(_ event: CodeDeviceEvent, request: UUID) {
        guard request == generation else { return }
        switch event {
        case .bearerRejected:
            guard !foreground.isEmpty, recentlyInteracted() else {
                workspace?.invalidateLocally()
                workspace = nil
                state = .idle
                return
            }
            // A newly proved device might also lack access to this resource.
            // Never turn a persistent resource 401 into a challenge loop.
            if let rejectedAt, Date().timeIntervalSince(rejectedAt) < 10 {
                workspace?.invalidateLocally()
                workspace = nil
                state = .unavailable
            } else {
                rejectedAt = Date()
                reconnect(fromInput: false)
            }
        case .verificationRequired: verificationRequired = true
        case .revoked: Task { if generation == request { await forget(revoked: true) } }
        case .unavailable:
            workspace?.invalidateLocally()
            workspace = nil
            state = .unavailable
        }
    }

    func remember(_ selection: TrustedPairingStore.Selection?, workspace: CodeWorkspaceClient) {
        guard let id = saved?.id, workspace.isTrusted, state == .connected,
              self.workspace?.sharesLease(with: workspace) == true else { return }
        selectionTask?.cancel()
        selectionTask = Task {
            guard !Task.isCancelled else { return }
            try? await store.remember(selection, id: id)
        }
    }

    func forget(revoked: Bool = false) async {
        guard let entry = saved, state != .deleting else { return }
        state = .deleting
        generation = UUID()
        restoring?.cancel()
        restoring = nil
        retry?.cancel()
        selectionTask?.cancel()
        workspace?.invalidateLocally()
        workspace = nil
        verificationRequired = false
        deletionFailed = false
        do {
            try await store.forget(id: entry.id, revoked: revoked)
            saved = nil
            state = revoked ? .removed : .disconnected
        } catch {
            deletionFailed = true
            state = .storage
            return
        }
        let oldTemporary = temporary
        temporary = nil
        if !revoked {
            removalPending = true
            Task {
                if let oldTemporary { try? await oldTemporary.logout() }
                await deliverRemovals()
            }
        }
    }

    func dismissRemoval() { if state == .removed { state = .disconnected } }

    func deliverRemovals() async {
        guard !delivering else { return }
        delivering = true
        defer { delivering = false }
        guard let entries = try? await store.pendingRemovals() else { return }
        removalPending = !entries.isEmpty
        for entry in entries {
            do {
                try await entry.deliver()
                try await store.delivered(entry)
            } catch { continue }
        }
        if let remaining = try? await store.pendingRemovals() { removalPending = !remaining.isEmpty }
        removalRetry?.cancel()
        if removalPending, !foreground.isEmpty {
            removalRetry = Task {
                do { try await Task.sleep(for: .seconds(Int.random(in: 30...60))) } catch { return }
                guard !foreground.isEmpty else { return }
                await deliverRemovals()
            }
        }
    }
}
