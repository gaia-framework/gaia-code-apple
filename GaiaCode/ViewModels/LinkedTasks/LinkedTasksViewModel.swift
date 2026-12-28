import Foundation
import GaiaSDK
import Observation

@MainActor @Observable
final class LinkedTasksViewModel {
    let api: any LinkedTaskClient
    let catalog: CodeCapabilities
    private let rows: [CodeSession]
    private var membership: [String: CodeProjects.Assignment] = [:]
    private(set) var projects: [CodeProjects.Project] = []
    private(set) var project = ""
    private(set) var selection: [String]
    private(set) var details: [String: CodeSession] = [:]
    private(set) var results: [String: LinkedTaskResult] = [:]
    private(set) var loading = false
    let group: CheckGroupModel
    private var pairBusy = false
    private(set) var busy: Bool {
        get { pairBusy || group.busy }
        set { pairBusy = newValue }
    }
    private(set) var failed = false
    private var generation = UUID()
    private var organizationVersion: Int?
    private(set) var saved: [CodeProjects.LinkedCheck] = []
    private(set) var warning: String?

    init(api: any LinkedTaskClient, catalog: CodeCapabilities, rows: [CodeSession], current: String?) {
        group = CheckGroupModel(api: api, catalog: catalog)
        self.api = api
        self.catalog = catalog
        self.rows = rows
        selection = [current ?? "", ""]
    }

    var choices: [CodeSession] {
        rows.filter { row in
            let assigned = membership[row.id]
            return (project.isEmpty || assigned?.projectId == project) &&
                (assigned?.archivedVersion ?? 0) < row.version
        }
    }

    var paired: Bool {
        selection.allSatisfy { !$0.isEmpty } && selection[0] != selection[1]
    }

    func filter(_ id: String) {
        guard !busy, project != id else { return }
        project = id
        group.resetSelection()
        selection = ["", ""]
        clear()
    }

    func choose(_ id: String, at slot: Int) {
        guard !busy, selection.indices.contains(slot), id != selection[slot],
              id.isEmpty || (choices.contains { $0.id == id } && !selection.contains(id)) else { return }
        selection[slot] = id
        clear()
    }

    private func clear() {
        generation = UUID()
        details = [:]
        results = [:]
        loading = false
    }

    private func apply(_ organization: CodeProjects) {
        group.load(organization)
        organizationVersion = organization.version
        projects = organization.projects
        membership = Dictionary(uniqueKeysWithValues: organization.items.map { ($0.sessionId, $0) })
        saved = catalog.linkedChecks == true ? organization.linkedChecks ?? [] : []
        warning = nil
    }

    func refresh() async {
        guard !busy else { return }
        clear()
        let token = generation
        loading = true
        failed = false
        defer { if token == generation { loading = false } }
        do {
            let organization = try await api.projects()
            guard token == generation, !Task.isCancelled else { return }
            apply(organization)
            if !project.isEmpty && !projects.contains(where: { $0.id == project }) { filter(""); return }
            let active = Set(choices.map(\.id))
            let surviving = selection.map { active.contains($0) ? $0 : "" }
            if surviving != selection && selection != saved.map(\.sessionId) { selection = surviving; return }
        } catch {
            if token == generation && !Task.isCancelled { failed = true }
            return
        }
        guard paired else { return }
        await withTaskGroup(of: (String, CodeSession?).self) { group in
            for id in selection {
                group.addTask { [api] in (id, try? await api.detail(id: id)) }
            }
            for await (id, item) in group {
                guard token == generation, !Task.isCancelled else { return }
                if let item, item.id == id { details[id] = item }
                else { results[id] = .unavailable }
            }
        }
    }

    func checks(for id: String) -> LinkedTaskRequest? {
        guard let session = details[id], results[id]?.retry == nil else { return nil }
        return LinkedTaskRequest(session, catalog: catalog, action: .checks)
    }

    func canHandoff(to id: String) -> Bool {
        guard paired, let session = details[id],
              selection.allSatisfy({ details[$0] != nil && results[$0]?.retry == nil }) else { return false }
        return !LinkedTaskRequest.models(for: session, catalog: catalog).isEmpty
    }

    func openSavedPair() async {
        guard !busy, !loading, saved.count == 2 else { return }
        project = ""
        let ids = saved.map(\.sessionId)
        if ids == selection { await refresh() }
        else { clear(); selection = ids }
    }

    func forgetPair() async {
        guard !busy, !loading, saved.count == 2, let version = organizationVersion else { return }
        busy = true
        defer { busy = false }
        do {
            let updated = try await api.updateProjects(.unlinkChecks, version: version)
            guard updated.version > version, updated.linkedChecks == nil else { throw NetworkError.invalidResponse }
            apply(updated)
        } catch {
            warning = "Couldn’t confirm removal. Refresh to check the saved pair."
        }
    }

    var pending: [CodeProjects.LinkedCheck] {
        guard warning == nil, paired, saved.map(\.sessionId) == selection else { return [] }
        return saved.filter { entry in
            guard results[entry.sessionId] == nil, let session = details[entry.sessionId] else { return false }
            return entry.matches(session) && checks(for: entry.sessionId) != nil
        }
    }

    func resumePending() async {
        let entries = pending
        guard !busy, !loading, !entries.isEmpty else { return }
        busy = true
        var requests: [LinkedTaskRequest] = []
        do {
            let updated = try await api.projects()
            guard updated.linkedChecks == saved else { throw NetworkError.invalidResponse }
            apply(updated)
            for entry in entries {
                let id = entry.sessionId
                do {
                    let latest = try await api.detail(id: id)
                    guard latest.targetId == details[id]?.targetId,
                          let request = LinkedTaskRequest(latest, catalog: catalog, action: .checks, savedCheck: entry)
                    else {
                        details[id] = nil
                        results[id] = .outdated
                        continue
                    }
                    requests.append(request)
                } catch {
                    details[id] = nil
                    results[id] = .unavailable
                }
            }
        } catch {
            warning = "Couldn’t verify the saved pair. Refresh before resuming."
        }
        busy = false
        if !requests.isEmpty && !Task.isCancelled { await send(requests) }
    }

    func rerun(_ ids: [String]) async {
        guard !busy, !loading, paired else { return }
        let requests = ids.compactMap(checks)
        guard requests.count == ids.count, (1...2).contains(ids.count), Set(ids).count == ids.count else { return }
        guard ids.count == 2 && catalog.linkedChecks == true else {
            await send(requests)
            return
        }
        guard let version = organizationVersion, warning == nil, ids == selection else { return }
        busy = true
        do {
            let updated = try await api.updateProjects(.linkChecks(first: ids[0], second: ids[1]), version: version)
            guard updated.version > version, let entries = updated.linkedChecks, entries.map(\.sessionId) == ids else {
                throw NetworkError.invalidResponse
            }
            apply(updated)
            let planned = zip(requests, entries).compactMap { request, entry in
                LinkedTaskRequest(request.session, catalog: catalog, action: .checks, savedCheck: entry)
            }
            busy = false
            guard planned.count == 2 else {
                warning = "A review changed. Refresh both tasks before running checks."
                return
            }
            if !Task.isCancelled { await send(planned) }
        } catch {
            busy = false
            warning = "Couldn’t confirm the saved pair. Refresh to check it before retrying."
        }
    }

    func retry(_ id: String) async {
        guard let request = results[id]?.retry else { return }
        await send([request])
    }

    func handoff(_ request: LinkedTaskRequest) async -> Bool {
        let session = request.session
        guard !busy, !loading, case .handoff = request.action, canHandoff(to: session.id),
              let current = details[session.id], current.version == session.version,
              current.targetId == session.targetId, current.review?.revision == session.review?.revision else { return false }
        if catalog.targets.contains(where: { $0.id == session.targetId && $0.local == true }) {
            guard catalog.verifiesWorktree(session) else { return false }
            busy = true
            let status = try? await api.freshness(of: session)
            busy = false
            guard status == .current, !Task.isCancelled else { return false }
        }
        await send([request])
        return true
    }

    private func send(_ requests: [LinkedTaskRequest]) async {
        guard !busy, !loading, paired else { return }
        busy = true
        defer { busy = false }
        await withTaskGroup(of: (String, LinkedTaskResult, CodeSession?).self) { group in
            for request in requests {
                group.addTask { [api, catalog] in
                    let source = request.session
                    do {
                        let receipt = try await api.submit(request, catalog: catalog)
                        guard receipt.id == source.id, receipt.targetId == source.targetId,
                              receipt.version >= source.version else { return (source.id, .denied, nil) }
                        return (source.id, .accepted, receipt)
                    } catch {
                        return (source.id, .failure(error, request: request), nil)
                    }
                }
            }
            for await (id, result, receipt) in group {
                results[id] = result
                if result.retry == nil { details[id] = receipt }
            }
        }
    }
}
