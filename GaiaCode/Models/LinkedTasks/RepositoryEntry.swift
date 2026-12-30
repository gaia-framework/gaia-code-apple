import Foundation
import GaiaSDK

/// One row per task. Only a freshly authorized detail can open another checkout.
struct RepositoryEntry: Identifiable {
    let id: String
    let target: String?
    let repository: String
    let branch: String
    let host: String
    let status: String
    let files: Int?
    let checks: [String]?
    let link: URL?
    let pullState: String

    init(_ session: CodeSession) {
        id = session.id
        target = session.targetId
        repository = session.repository
        branch = session.branch
        host = session.host
        status = Self.status(session.state, needsInput: session.question != nil || session.approval != nil)
        files = session.review?.files?.count
        checks = session.review?.checks.map(\.status)
        link = session.githubPullRequestURL
        pullState = Self.pullState(ready: session.pullRequestReady, merged: session.mergedSha)
    }

    init(_ task: CodeSession.RelatedTask) {
        id = task.id
        target = task.targetId
        repository = task.repository
        branch = task.branch
        host = task.host
        status = Self.status(task.state, needsInput: task.needsInput)
        files = task.changedFiles
        checks = task.checks
        link = task.githubPullRequestURL
        pullState = Self.pullState(ready: task.pullRequestReady, merged: task.mergedSha)
    }

    private static func status(_ state: String, needsInput: Bool) -> String {
        if needsInput { return "Needs you" }
        return state == "review" ? "Completed" : state.capitalized
    }

    private static func pullState(ready: Bool?, merged: String?) -> String {
        if merged != nil { return "Merged" }
        return ready == true ? "Ready" : "Draft"
    }

    var metadata: String {
        var details = [status]
        if let files { details.append(files == 1 ? "1 file" : "\(files) files") }
        switch RepositoryTotals(files: [], checks: [checks]).checks {
        case .passed: details.append("Checks passed")
        case .failed: details.append("Checks failed")
        case .incomplete: details.append("Checks incomplete")
        case .noResults: break
        }
        return details.joined(separator: " · ")
    }

    func matches(_ filter: String) -> Bool {
        filter.isEmpty || [repository, host, branch, metadata, link?.lastPathComponent ?? ""].contains {
            $0.localizedCaseInsensitiveContains(filter)
        }
    }

    func represents(_ session: CodeSession) -> Bool {
        id.utf8.elementsEqual(session.id.utf8) && target.map { Data($0.utf8) } == session.targetId.map { Data($0.utf8) }
    }

    static func group(root: CodeSession, current: CodeSession) -> [RepositoryEntry]? {
        let primary = RepositoryEntry(root)
        if !primary.represents(current), current.parentTaskId?.utf8.elementsEqual(root.id.utf8) != true {
            return nil
        }
        let rows = [primary] + (root.relatedTasks ?? []).map(RepositoryEntry.init)
        guard Set(rows.map(\.id)).count == rows.count, rows.contains(where: { $0.represents(current) }) else {
            return nil
        }
        return rows.map { $0.represents(current) ? RepositoryEntry(current) : $0 }
    }
}
