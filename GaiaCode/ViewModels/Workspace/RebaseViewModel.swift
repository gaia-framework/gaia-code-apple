import Foundation
import GaiaSDK
import Observation

@Observable @MainActor
final class RebaseViewModel {
    typealias Choice = CodeRebasePreview.Choice
    private(set) var preview: CodeRebasePreview?
    private(set) var reviewed: [ResolvedConflict] = []
    private(set) var busy = false
    private(set) var failure: String?
    var selections: [String: Choice.Side] = [:]

    struct ResolvedConflict: Identifiable {
        let conflict: CodeRebasePreview.Conflict
        let side: Choice.Side
        var id: String { conflict.id }
    }

    private let load: () async throws -> CodeRebasePreview
    private let resolve: ([Choice]) async throws -> CodeRebasePreview
    private let apply: () async throws -> Void

    init(
        load: @escaping () async throws -> CodeRebasePreview,
        resolve: @escaping ([Choice]) async throws -> CodeRebasePreview,
        apply: @escaping () async throws -> Void
    ) {
        self.load = load
        self.resolve = resolve
        self.apply = apply
    }

    convenience init(workspace: CodeWorkspaceClient, task: CodeSession, catalog: CodeCapabilities) {
        var current: CodeRebasePlan?
        self.init(
            load: {
                let result = try await workspace.previewRebase(in: task, capabilities: catalog)
                current = result
                return result.preview
            },
            resolve: { choices in
                guard let plan = current else { throw NetworkError.invalidResponse }
                let result = try await workspace.resolveRebase(
                    plan, adding: choices, capabilities: catalog, requestId: UUID())
                current = result
                return result.preview
            },
            apply: {
                guard let plan = current else { throw NetworkError.invalidResponse }
                _ = try await workspace.applyRebase(plan, capabilities: catalog, requestId: UUID())
            })
    }

    var canContinue: Bool {
        guard let preview, preview.target != preview.base, !busy, failure == nil else { return false }
        return preview.ready || preview.conflicts.allSatisfy { selections[$0.id] != nil }
    }

    func start() async {
        guard !busy, preview == nil, failure == nil else { return }
        busy = true
        defer { busy = false }
        do { preview = try await load() } catch {
            failure = "Couldn’t preview this branch. Refresh the task and verify that it is clean and unpublished."
        }
    }

    func previewChoices() async {
        guard let preview, !preview.ready, canContinue else { return }
        let resolved = preview.conflicts.compactMap { conflict in
            selections[conflict.id].map { ResolvedConflict(conflict: conflict, side: $0) }
        }
        busy = true
        defer { busy = false }
        do {
            self.preview = try await resolve(resolved.map { Choice(id: $0.id, side: $0.side) })
            reviewed += resolved
            selections = [:]
        } catch { failure = "The preview could not be confirmed. Close and review the latest branch before retrying." }
    }

    func approve() async -> Bool {
        guard canContinue && preview?.ready == true else { return false }
        busy = true
        defer { busy = false }
        do {
            try await apply()
            preview = nil
            return true
        } catch {
            failure = "Rebase unconfirmed. Close and check the branch before trying again."
            return false
        }
    }
}
