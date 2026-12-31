import Foundation
import GaiaSDK

extension SessionBrowserViewModel {
    private func backgroundTask(_ item: CodeSession) -> Bool {
        item.isActive && selected?.utf8.elementsEqual(item.id.utf8) != true
    }

    var sidebarRefresh: UUID? {
        guard catalog != nil, !renewalRequired, !failed, items.contains(where: backgroundTask) else { return nil }
        return generation
    }

    /// Keep this read independent of the current conversation, its files and the access renewal timer.
    func watchSidebar(_ sessions: CodeSessionsClient, generation token: UUID) async {
        while !Task.isCancelled, sidebarRefresh == token {
            let delay = sidebarStale || items.count > 500 ? 60 : 15
            do {
                try await Task.sleep(for: .seconds(delay))
            } catch { return }
            guard sidebarRefresh == token else { return }
            // Paired devices browse their authorized task list without an Assistant chat filter.
            await refreshSidebar { cursor in
                try await sessions.page(after: cursor, origin: nil)
            }
        }
    }

    func refreshSidebar(page: (String?) async throws -> CodeSessionsClient.Page) async {
        guard let token = sidebarRefresh, !Task.isCancelled else { return }
        let scope = catalog?.draftScope.map { Data($0.utf8) }
        func relevant() -> Bool {
            !Task.isCancelled && sidebarRefresh == token && scope == catalog?.draftScope.map { Data($0.utf8) }
        }
        var pending = Set(items.filter(backgroundTask).map { Data($0.id.utf8) })
        var cursor: String?
        var visited = Set<String>()
        var budget = items.count
        do {
            // Newest changes are first. Never traverse beyond the loaded window
            // just to find an unchanged row or disturb the user's paging cursor.
            repeat {
                let response = try await page(cursor)
                guard relevant() else { return }
                applySummaries(response.sessions, pending: &pending)
                budget -= response.sessions.count
                guard !pending.isEmpty, budget > 0, !response.sessions.isEmpty,
                      let next = response.next, visited.insert(next).inserted else { break }
                cursor = next
            } while true
            sidebarStale = false
        } catch {
            guard relevant(), !(error is CancellationError) else { return }
            handleListError(error, sidebarOnly: true)
        }
    }

    private func applySummaries(_ summaries: [CodeSession], pending: inout Set<Data>) {
        var newer = [Data: CodeSession]()
        for summary in summaries {
            let id = Data(summary.id.utf8)
            if pending.remove(id) != nil { newer[id] = summary }
        }
        guard !newer.isEmpty else { return }
        var merged = items
        var changed = false
        for (index, item) in items.enumerated() where backgroundTask(item) {
            guard let summary = newer[Data(item.id.utf8)], summary.supersedes(item),
                  summary.targetId.map({ Data($0.utf8) }) == item.targetId.map({ Data($0.utf8) }) else { continue }
            merged[index] = summary
            changed = true
        }
        if changed { items = merged }
    }
}
