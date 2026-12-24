import GaiaSDK
import XCTest
@testable import GaiaCode

private enum Fixture {
    static func task(_ id: String, target: String = "alpha", version: Int = 2, revision: String = "abc", extra: String = "") throws -> CodeSession {
        try JSONDecoder().decode(CodeSession.self, from: Data("""
        {"id":"\(id)","targetId":"\(target)","title":"Review","repository":"App","branch":"main","host":"QA",
         "model":"first","state":"review","version":\(version),"updatedAt":"2026-01-01T00:00:00Z",
         "review":{"revision":"\(revision)","diff":"+new","truncated":false,"checks":[]} \(extra)}
        """.utf8))
    }

    static func catalog(local: Bool = false, linked: Bool = false) throws -> CodeCapabilities {
        try JSONDecoder().decode(CodeCapabilities.self, from: Data("""
        {"enabled":true,"version":1,"canCreate":true,"canReview":true,"projects":true,"linkedChecks":\(linked),"worktreeStatus":true,
         "models":["first","second"],"turnModels":true,"actions":["rerun"],
         "targets":[{"id":"alpha","name":"App","branch":"main","host":"QA","local":\(local)}]}
        """.utf8))
    }
}

private actor LinkedPeer: LinkedTaskClient {
    enum Outcome { case loss, stale, denied, mismatched, unreadable, changed, success, advanced, revised, saveLost, saveStale, replaced }
    var mode: Outcome
    private(set) var requests: [LinkedTaskRequest] = []
    init(_ outcome: Outcome) { mode = outcome }
    func set(_ value: Outcome) { mode = value }

    private var linked = false
    private var organizationVersion = 1

    func updateProjects(_ change: CodeProjects.Change, version: Int) async throws -> CodeProjects {
        guard version == organizationVersion else { throw NetworkError.invalidResponse }
        switch change {
        case .linkChecks(first: "a", second: "b"): linked = true
        case .unlinkChecks: linked = false
        default: throw NetworkError.invalidResponse
        }
        organizationVersion += 1
        if mode == .saveLost { throw URLError(.timedOut) }
        return try await projects()
    }

    func projects() async throws -> CodeProjects {
        let key = mode == .replaced ? "cccccccccccc" : "bbbbbbbbbbbb"
        let pair = linked ? """
        "linkedChecks":[
            {"sessionId":"a","version":2,"revision":"abc","requestId":"11111111-1111-4111-8111-aaaaaaaaaaaa"},
            {"sessionId":"b","version":\(mode == .saveStale ? 3 : 2),"revision":"abc","requestId":"22222222-2222-4222-8222-\(key)"}],
        """ : ""
        return try JSONDecoder().decode(CodeProjects.self, from: Data("""
        {\(pair)"version":\(organizationVersion),"projects":[{"id":"p","name":"Example","pinned":false}],
         "items":[{"sessionId":"a","projectId":"p","pinned":false,"archivedVersion":1},
                  {"sessionId":"archived","projectId":"p","pinned":false,"archivedVersion":2}]}
        """.utf8))
    }

    func detail(id: String) async throws -> CodeSession {
        if id == "b", mode == .unreadable { throw NetworkError.httpError(statusCode: 403, message: nil) }
        if id == "b", mode == .advanced { return try Fixture.task(id, version: 3) }
        if id == "b", mode == .revised { return try Fixture.task(id, revision: "changed") }
        return try Fixture.task(id)
    }

    func freshness(of session: CodeSession) async throws -> CodeSessionsClient.Freshness {
        mode == .changed ? .changed : .current
    }

    func submit(_ request: LinkedTaskRequest, catalog: CodeCapabilities) async throws -> CodeSession {
        requests.append(request)
        if request.session.id == "b" {
            switch mode {
            case .loss: throw URLError(.timedOut)
            case .stale: throw NetworkError.httpError(statusCode: 409, message: nil)
            case .denied: throw NetworkError.apiError(statusCode: 403, message: nil, code: nil)
            case .mismatched: return try Fixture.task("b", target: "other")
            default: break
            }
        }
        return try Fixture.task(request.session.id, version: 3)
    }
}

final class LinkedTasksTests: XCTestCase {
    @MainActor
    private func pair(_ peer: LinkedPeer, local: Bool = false, linked: Bool = false) async throws -> LinkedTasksViewModel {
        let rows = try ["a", "b", "archived"].map { try Fixture.task($0) }
        let model = try LinkedTasksViewModel(api: peer, catalog: Fixture.catalog(local: local, linked: linked), rows: rows, current: "a")
        await model.refresh()
        model.choose("b", at: 1)
        await model.refresh()
        return model
    }

    @MainActor
    func testSaveBeforeDispatchAndRetainServerIDsForRetry() async throws {
        let peer = LinkedPeer(.loss)
        let model = try await pair(peer, linked: true)
        await model.rerun(model.selection)
        let requests = await peer.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests.compactMap(\.savedCheck).sorted { $0.sessionId < $1.sessionId }, model.saved)
        XCTAssertTrue(model.pending.isEmpty)
        await peer.set(.success)
        await model.retry("b")
        let retry = await peer.requests.last
        XCTAssertEqual(retry?.savedCheck?.requestId, "22222222-2222-4222-8222-bbbbbbbbbbbb")
        await model.forgetPair()
        XCTAssertTrue(model.saved.isEmpty)
        let organization = try await peer.projects()
        XCTAssertNil(organization.linkedChecks)
        XCTAssertEqual(organization.version, 3)
    }

    @MainActor
    func testUnconfirmedOrStaleSaveDoesNotDispatch() async throws {
        for outcome in [LinkedPeer.Outcome.saveLost, .saveStale] {
            let peer = LinkedPeer(outcome)
            let model = try await pair(peer, linked: true)
            await model.rerun(model.selection)
            XCTAssertNotNil(model.warning)
            XCTAssertTrue(model.pending.isEmpty)
            let requests = await peer.requests
            XCTAssertTrue(requests.isEmpty)
        }
    }

    @MainActor
    func testOpenSavedPairWithoutLoadedRowsAndResumeOnlyUnchangedReview() async throws {
        for mode in [LinkedPeer.Outcome.advanced, .revised, .unreadable, .replaced] {
            let peer = LinkedPeer(.success)
            _ = try await peer.updateProjects(.linkChecks(first: "a", second: "b"), version: 1)
            let model = try LinkedTasksViewModel(api: peer, catalog: Fixture.catalog(linked: true), rows: [], current: nil)
            await model.refresh()
            await model.openSavedPair()
            await model.refresh()
            XCTAssertEqual(model.pending.map(\.sessionId), ["a","b"])
            await peer.set(mode)
            await model.resumePending()
            let requests = await peer.requests
            if mode == .replaced {
                XCTAssertNotNil(model.warning)
                XCTAssertTrue(requests.isEmpty)
            } else {
                XCTAssertEqual(requests.compactMap(\.savedCheck), [model.saved[0]])
                XCTAssertNil(model.details["b"])
            }
            XCTAssertTrue(model.pending.isEmpty)
        }
    }

    @MainActor
    func testAdvancedReviewIsAlreadyResolvedWhenReopened() async throws {
        let peer = LinkedPeer(.advanced)
        _ = try await peer.updateProjects(.linkChecks(first: "a", second: "b"), version: 1)
        let model = try await pair(peer, linked: true)
        XCTAssertEqual(model.pending.map(\.sessionId), ["a"])
        await model.resumePending()
        let requests = await peer.requests
        XCTAssertEqual(requests.compactMap(\.savedCheck), [model.saved[0]])
    }

    @MainActor
    func testProjectFilterExcludesArchivesAndClearsPair() async throws {
        let model = try await pair(LinkedPeer(.success))
        XCTAssertEqual(model.choices.map(\.id), ["a", "b"])
        model.choose("a", at: 1)
        XCTAssertEqual(model.selection, ["a", "b"])
        model.filter("p")
        XCTAssertEqual(model.choices.map(\.id), ["a"])
        XCTAssertTrue(model.details.isEmpty)
        XCTAssertFalse(model.paired)
    }

    @MainActor
    func testRetryOnlyLostReceiptAndReuseIdentity() async throws {
        let peer = LinkedPeer(.loss)
        let model = try await pair(peer)
        await model.rerun(["a", "a"])
        let ignored = await peer.requests
        XCTAssertTrue(ignored.isEmpty)
        await model.rerun(["a", "b"])
        XCTAssertEqual(model.details["a"]?.version, 3)
        XCTAssertNil(model.checks(for: "b"))
        XCTAssertFalse(model.canHandoff(to: "a"))
        let prior = try XCTUnwrap(model.results["b"]?.retry)
        await peer.set(.success)
        await model.retry("b")
        let requests = await peer.requests
        XCTAssertEqual(requests.filter { $0.session.id == "a" }.count, 1)
        XCTAssertEqual(requests.filter { $0.session.id == "b" }.map(\.requestID), [prior.requestID, prior.requestID])
        XCTAssertEqual(model.details["b"]?.version, 3)
    }

    @MainActor
    func testPartialFailureHidesUnsafeSideOnly() async throws {
        for outcome in [LinkedPeer.Outcome.stale, .denied, .mismatched, .unreadable] {
            let peer = LinkedPeer(outcome)
            let model = try await pair(peer)
            if outcome != .unreadable { await model.rerun(["b"]) }
            XCTAssertNil(model.details["b"])
            XCTAssertNil(model.results["b"]?.retry)
            XCTAssertNotNil(model.checks(for: "a"))
            XCTAssertFalse(model.canHandoff(to: "a"))
            await peer.set(.success)
            await model.refresh()
            XCTAssertTrue(model.canHandoff(to: "b"))
        }
    }

    @MainActor
    func testLocalHandoffRechecksFreshnessAndRetriesOnlyApprovedText() async throws {
        let peer = LinkedPeer(.changed)
        let model = try await pair(peer, local: true)
        let task = try XCTUnwrap(model.details["b"])
        let request = try XCTUnwrap(LinkedTaskRequest(task, catalog: model.catalog,
                                                     action: .handoff(prompt: "  check this  ", model: "second")))
        let stale = await model.handoff(request)
        XCTAssertFalse(stale)
        let before = await peer.requests
        XCTAssertTrue(before.isEmpty)
        await peer.set(.loss)
        let attempted = await model.handoff(request)
        XCTAssertTrue(attempted)
        await peer.set(.success)
        await model.retry("b")
        let requests = await peer.requests
        XCTAssertEqual(requests.map(\.requestID), [request.requestID, request.requestID])
        for item in requests {
            guard case let .handoff(prompt, model) = item.action else { return XCTFail("Wrong operation") }
            XCTAssertEqual(prompt, "check this")
            XCTAssertEqual(model, "second")
            XCTAssertEqual(item.session.id, "b")
        }
    }

    func testUnsupportedTaskOrUnapprovedInstructionsNeverPlanWork() throws {
        let catalog = try Fixture.catalog()
        let draft = LinkedTaskRequest.Action.handoff(prompt: "review", model: "first")
        for row in try [Fixture.task("a", target: "unknown"), Fixture.task("a", extra: #","queuedPrompt":"busy""#)] {
            XCTAssertNil(LinkedTaskRequest(row, catalog: catalog, action: .checks))
            XCTAssertNil(LinkedTaskRequest(row, catalog: catalog, action: draft))
        }
        for extra in [#","routine":{"id":"r","name":"nightly","kind":"checks","revision":"one"}"#, #","interruptedBase":"abc""#] {
            let row = try Fixture.task("a", extra: extra)
            XCTAssertNotNil(LinkedTaskRequest(row, catalog: catalog, action: .checks))
            XCTAssertNil(LinkedTaskRequest(row, catalog: catalog, action: draft))
        }
        let row = try Fixture.task("a")
        for prompt in ["  ", String(repeating: "a", count: 4_001)] {
            XCTAssertNil(LinkedTaskRequest(row, catalog: catalog, action: .handoff(prompt: prompt, model: "first")))
        }
        XCTAssertNil(LinkedTaskRequest(row, catalog: catalog, action: .handoff(prompt: "hi", model: "not-granted")))
    }
}
