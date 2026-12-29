#if DEBUG && os(iOS)
import GaiaSDK
import SwiftUI

/// A standalone preview for SwiftUI interaction tests. All operations stay in memory.
struct LinkedTasksPreview: View {
    @State private var peer = try? PreviewTasks()

    var body: some View {
        if let peer {
            LinkedTasksView(api: peer, catalog: peer.catalog, rows: peer.tasks, current: "one") { _ in
                // The fixture hosts the comparison without a session navigator.
            }
        }
    }
}

private actor PreviewTasks: LinkedTaskClient {
    let catalog: CodeCapabilities
    let tasks: [CodeSession]

    init() throws {
        let groups = CommandLine.arguments.contains("--check-group")
        let decoder = JSONDecoder()
        catalog = try decoder.decode(CodeCapabilities.self, from: Data("""
        {"enabled":true,"version":1,"canCreate":true,"canReview":true,"projects":true,"actions":["rerun"],
         "models":["Standard","Fast"],"turnModels":true,"linkedChecks":true,"checkBatches":\(groups),
         "targets":[{"id":"app","name":"Demo","host":"Preview","branch":"main"}]}
        """.utf8))
        tasks = try [("one","Calendar"),("two","Reminders")].map { id, name in
            try decoder.decode(CodeSession.self, from: Data("""
            {"id":"\(id)","targetId":"app","title":"Check dates","repository":"\(name)","branch":"main",
             "model":"Standard","host":"Preview","state":"review","version":2,"updatedAt":"2026-01-01T00:00:00Z",
             "history":[{"summary":"Check the date format."}],
             "review":{"revision":"0f2da420ab","diff":"+new","truncated":false,
             "checks":[{"name":"Unit tests","status":"passed","output":"All checks passed"}]}}
            """.utf8))
        }
    }

    func capabilities() async throws -> CodeCapabilities { catalog }

    private var batch = [CodeProjects.CheckReview]()
    private var batchVersion = 1
    private var saved = ProcessInfo.processInfo.arguments.contains("--saved-checks")

    func projects() async throws -> CodeProjects {
        if catalog.checkBatches == true {
            let entries = batch.enumerated().map { index, entry in
                """
                {"sessionId":"\(entry.sessionId)","version":\(entry.version),"revision":"\(entry.revision)",
                 "requestId":"11111111-1111-4111-8111-aaaaaaaaaaa\(index)"}
                """
            }
            let receipts = entries.isEmpty ? "" : #","checkBatch":["# + entries.joined(separator: ",") + "]"
            return try JSONDecoder().decode(CodeProjects.self, from: Data("""
                {"version":\(batchVersion),"projects":[],"items":[]\(receipts)}
                """.utf8))
        }
        let pair = saved ? """
        "linkedChecks":[
            {"sessionId":"one","version":2,"revision":"0f2da420ab","requestId":"11111111-1111-4111-8111-aaaaaaaaaaaa"},
            {"sessionId":"two","version":1,"revision":"earlier","requestId":"22222222-2222-4222-8222-bbbbbbbbbbbb"}],
        """ : ""
        return try JSONDecoder().decode(CodeProjects.self, from: Data("""
        {\(pair)"version":\(saved ? 1 : 2),"projects":[],"items":[]}
        """.utf8))
    }

    func updateProjects(_ change: CodeProjects.Change, version: Int) async throws -> CodeProjects {
        if catalog.checkBatches == true, version == batchVersion {
            switch change {
            case .saveCheckBatch(let entries): batch = entries
            case .forgetCheckBatch: batch.removeAll()
            default: throw NetworkError.invalidResponse
            }
            batchVersion += 1
            return try await projects()
        }
        guard case .unlinkChecks = change, saved, version == 1 else { throw NetworkError.invalidResponse }
        saved = false
        return try await projects()
    }

    func detail(id: String) async throws -> CodeSession {
        guard let task = tasks.first(where: { $0.id == id }) else { throw NetworkError.invalidResponse }
        return task
    }

    func freshness(of _: CodeSession) async throws -> CodeSessionsClient.Freshness { .current }

    func submit(_ request: LinkedTaskRequest, catalog _: CodeCapabilities) async throws -> CodeSession {
        if request.grouped, request.savedCheck?.matches(request.session) == true { return request.session }
        if case .checks = request.action {
            guard request.session.id == "one", request.savedCheck?.requestId == "11111111-1111-4111-8111-aaaaaaaaaaaa"
            else { throw NetworkError.invalidResponse }
        }
        if case let .handoff(prompt, model) = request.action {
            guard model == "Fast", prompt.contains("Check the date format."), prompt.contains("Also check UTC.") else {
                throw NetworkError.invalidResponse
            }
        }
        return request.session
    }
}
#endif
