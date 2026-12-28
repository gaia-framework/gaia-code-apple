import Foundation
import GaiaSDK
import Observation

/// Groups are independent of the two-task comparison. No prompts or files cross task boundaries.
@MainActor @Observable
final class CheckGroupModel {
    typealias Receipt = CodeProjects.LinkedCheck

    private let api: any LinkedTaskClient
    private let catalog: CodeCapabilities
    private var version: Int?
    private(set) var busy = false
    private(set) var saved = [Receipt]()
    private(set) var selected = [String]()
    private(set) var status = [String: String]()
    private(set) var message = ""
    private(set) var needsRefresh = false

    init(api: any LinkedTaskClient, catalog: CodeCapabilities) {
        self.api = api
        self.catalog = catalog
    }

    var available: Bool {
        catalog.available && catalog.canReview && catalog.checkBatches == true
    }

    var ids: [String] { saved.isEmpty ? selected : saved.map(\.sessionId) }

    func load(_ organization: CodeProjects) {
        guard !busy else { return }
        version = organization.version
        let entries = available ? organization.checkBatch ?? [] : []
        if saved != entries || needsRefresh {
            saved = entries
            resetSelection()
        }
        needsRefresh = false
    }

    func resetSelection() {
        guard !busy else { return }
        selected.removeAll()
        status.removeAll()
        message = ""
    }

    func toggle(_ id: String) {
        guard available, !busy, saved.isEmpty, !needsRefresh else { return }
        if let index = selected.firstIndex(of: id) {
            selected.remove(at: index)
        } else if selected.count < 8, !id.isEmpty {
            selected.append(id)
        }
        message = ""
    }

    func visible(in rows: [CodeSession]) -> Bool {
        Set(ids).isSubset(of: Set(rows.map(\.id)))
    }

    func run(in rows: [CodeSession]) async {
        let requested = ids
        guard available, !busy, !needsRefresh, let version, (2...8).contains(requested.count),
            Set(requested).count == requested.count, visible(in: rows)
        else { return }

        busy = true
        defer { busy = false }
        status.removeAll()
        message = "Confirming current reviews…"
        do {
            let current = try await authority()
            let tasks = try await read(requested, rows: rows, authority: current)
            if saved.isEmpty {
                let reviews = tasks.compactMap { CodeProjects.CheckReview($0, capabilities: current) }
                guard reviews.count == requested.count,
                    tasks.allSatisfy({ task in
                        rows.contains {
                            $0.id == task.id && $0.version == task.version
                                && ($0.review == nil || $0.review?.revision == task.review?.revision)
                        }
                    })
                else {
                    message = "A review changed. Reopen Linked tasks to update your selection."
                    return
                }
                try Task.checkCancellation()
                let updated = try await api.updateProjects(.saveCheckBatch(reviews), version: version)
                guard updated.version > version, let group = updated.checkBatch, group.count == tasks.count,
                    zip(group, tasks).allSatisfy({ $0.matches($1) }),
                    Set(group.compactMap { UUID(uuidString: $0.requestId) }).count == tasks.count
                else { throw NetworkError.invalidResponse }
                self.version = updated.version
                saved = group
                selected.removeAll()
            }
            try await dispatch(tasks)
        } catch {
            requireRefresh("Couldn’t confirm the check group. Refresh Linked tasks before continuing.")
        }
    }

    private func authority() async throws -> CodeCapabilities {
        try Task.checkCancellation()
        let current = try await api.capabilities()
        guard current.available, current.canReview, current.checkBatches == true,
            current.draftScope == catalog.draftScope
        else { throw NetworkError.invalidResponse }
        return current
    }

    private func read(_ ids: [String], rows: [CodeSession], authority: CodeCapabilities) async throws -> [CodeSession] {
        var tasks = [CodeSession]()
        for id in ids {
            try Task.checkCancellation()
            guard let row = rows.first(where: { $0.id == id }) else { throw NetworkError.invalidResponse }
            let current = try await api.detail(id: id)
            guard current.id == id, current.version >= row.version,
                let target = current.targetId, !target.isEmpty, row.targetId == nil || row.targetId == target,
                catalog.targets.contains(where: { $0.id == target }),
                authority.targets.contains(where: { $0.id == target })
            else { throw NetworkError.invalidResponse }
            tasks.append(current)
        }
        return tasks
    }

    private func checkSaved() async throws {
        let current = try await api.projects()
        guard let version, current.version >= version, current.checkBatch == saved else {
            throw NetworkError.invalidResponse
        }
        self.version = current.version
    }

    private func dispatch(_ tasks: [CodeSession]) async throws {
        let pending = zip(saved, tasks).filter { entry, task in
            entry.matches(task) && CodeProjects.CheckReview(task, capabilities: catalog) != nil
        }
        for task in tasks { status[task.id] = "Skipped · review changed or unavailable" }
        for (entry, _) in pending { status[entry.sessionId] = "Waiting" }
        var accepted = 0
        message = "Sending checks in pairs…"
        // Recheck grants and the saved receipt set before each pair, including on resume.
        for index in stride(from: 0, to: pending.count, by: 2) {
            try await checkSaved()
            let current = try await authority()
            let requests = pending[index...].prefix(2).compactMap { entry, task in
                LinkedTaskRequest(task, catalog: current, action: .checks, savedCheck: entry, grouped: true)
            }
            guard requests.count == min(2, pending.count - index) else { throw NetworkError.invalidResponse }
            try Task.checkCancellation()
            let outcomes = await submit(requests, current: current)
            var denied = false
            for (id, result) in outcomes {
                switch result {
                case .accepted:
                    accepted += 1
                    status[id] = "Request accepted"
                case .denied, .unavailable:
                    denied = true
                    status[id] = "Access unavailable"
                case .uncertain: status[id] = "Unconfirmed · refresh and resume"
                case .outdated: status[id] = "Review changed"
                case .rejected: status[id] = "Request declined"
                }
            }
            if denied { throw NetworkError.invalidResponse }
        }
        if pending.isEmpty {
            try await checkSaved()
            message = "No unchanged reviews remain. Refresh results or open a task."
        } else {
            message = "\(accepted) of \(pending.count) requests accepted. Refresh results to see the checks."
        }
    }

    private func submit(_ requests: [LinkedTaskRequest], current: CodeCapabilities) async -> [(String, LinkedTaskResult)] {
        await withTaskGroup(of: (String, LinkedTaskResult).self) { group in
            for request in requests {
                group.addTask { [api] in
                    let task = request.session
                    do {
                        try Task.checkCancellation()
                        let result = try await api.submit(request, catalog: current)
                        guard result.id == task.id, result.targetId == task.targetId, result.version >= task.version
                        else { return (task.id, .denied) }
                        return (task.id, .accepted)
                    } catch {
                        return (task.id, .failure(error, request: request))
                    }
                }
            }
            var results = [(String, LinkedTaskResult)]()
            for await outcome in group { results.append(outcome) }
            return results
        }
    }

    func refreshResults(in rows: [CodeSession]) async {
        guard available, !busy, !needsRefresh, !saved.isEmpty, visible(in: rows) else { return }
        busy = true
        defer { busy = false }
        status.removeAll()
        message = "Reading the latest reviews…"
        do {
            let current = try await authority()
            try await checkSaved()
            let tasks = try await read(ids, rows: rows, authority: current)
            for (entry, task) in zip(saved, tasks) {
                status[entry.sessionId] = Self.summary(task, receipt: entry)
            }
            message = "Latest saved results. Refresh again if a task is running."
        } catch {
            requireRefresh("Results unavailable. Refresh Linked tasks to check access.")
        }
    }

    private static func summary(_ task: CodeSession, receipt: Receipt) -> String {
        guard task.state == "review", let review = task.review else { return task.state.capitalized }
        guard review.revision == receipt.revision else { return "Revision changed · open task" }
        let label = switch review.checkStatus {
        case .passed: "Checks passed"
        case .failed: "Checks failed"
        case .incomplete: "Checks incomplete"
        case .noResults: "No checks recorded"
        }
        return "\(label) · \(review.revision.prefix(9))"
    }

    func forget() async {
        guard available, !busy, !needsRefresh, !saved.isEmpty, let version else { return }
        busy = true
        message = "Removing saved group…"
        defer { busy = false }
        do {
            _ = try await authority()
            try Task.checkCancellation()
            let updated = try await api.updateProjects(.forgetCheckBatch, version: version)
            guard updated.version > version, updated.checkBatch == nil else { throw NetworkError.invalidResponse }
            self.version = updated.version
            selected.removeAll()
            saved.removeAll()
            status.removeAll()
            message = "Group cleared. Running tasks continue."
        } catch {
            requireRefresh("Couldn’t confirm removal. Refresh Linked tasks to check the group.")
        }
    }

    private func requireRefresh(_ notice: String) {
        for (id, value) in status where value == "Waiting" { status[id] = "Not sent" }
        needsRefresh = true
        message = notice
    }
}
