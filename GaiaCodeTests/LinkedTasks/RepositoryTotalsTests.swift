import GaiaSDK
import XCTest
@testable import GaiaCode

final class RepositoryTotalsTests: XCTestCase {
    @MainActor func testRepositorySearchUsesLiveSelectionAndValidatesMembership() throws {
        func pullRequest(_ repository: String, _ id: Int) -> String {
            "https://github.com/example/\(repository)/pull/\(id)"
        }
        let tasks: [[String: Any]] = (1...15).map { id in
            ["id": "child-\(id)", "targetId": "repo-\(id)", "repository": "Feature \(id)",
             "branch": "topic/\(id)", "host": "Local Agent", "version": 1, "state": "running",
             "needsInput": false, "pullRequest": pullRequest("feature", id)]
        }
        func session(_ fields: [String: Any]) throws -> CodeSession {
            let base: [String: Any] = [
                "id": "root", "targetId": "main", "title": "Calendar", "branch": "feat/base",
                "repository": "Calendar", "host": "Docker", "model": "test", "version": 2,
                "state": "review", "updatedAt": "2026-10-12T12:00:00Z"
            ]
            let data = try JSONSerialization.data(withJSONObject: base.merging(fields) { _, new in new })
            return try JSONDecoder().decode(CodeSession.self, from: data)
        }
        let parent = try session(["relatedTasks": tasks])
        let current = try session(["id": "child-15", "parentTaskId": "root", "targetId": "repo-15",
                                   "repository": "Widget", "branch": "topic/widget", "github": true,
                                   "pullRequest": pullRequest("widget", 68)])
        let group = try XCTUnwrap(RepositoryEntry.group(root: parent, current: current))
        XCTAssertEqual(group.count, 16)
        XCTAssertEqual(group.filter { $0.matches("WIDGET") }.map(\.id), ["child-15"])
        XCTAssertEqual(group.filter { $0.matches("68") }.map(\.status), ["Completed"])
        let unlinked = try session(["pullRequest": pullRequest("widget", 68)])
        XCTAssertFalse(RepositoryEntry(unlinked).matches("68"))
        XCTAssertEqual(group.filter { $0.matches("topic/14") }.map(\.repository), ["Feature 14"])
        XCTAssertEqual(group.filter { $0.matches("Local Agent") }.count, 14)
        for wrong in [
            ["id": "child-15", "parentTaskId": "different", "targetId": "repo-15"],
            ["id": "child-15", "parentTaskId": "root", "targetId": "different"],
            ["id": "other", "parentTaskId": "root", "targetId": "repo-15"]
        ] {
            XCTAssertNil(RepositoryEntry.group(root: parent, current: try session(wrong)))
        }
    }

    func testThreeEightAndSixteenRepositories() {
        for count in [3, 8, 16] {
            let totals = RepositoryTotals(files: Array(repeating: 2, count: count),
                                          checks: Array(repeating: ["passed"], count: count))
            XCTAssertEqual(totals.files, count * 2)
            XCTAssertEqual(totals.checks, .passed)
        }
    }

    func testMissingChecksAndUnknownCountsCannotImplySuccess() {
        XCTAssertNil(RepositoryTotals(files: [1, nil, 2], checks: []).files)
        XCTAssertNil(RepositoryTotals(files: [1, Int.max], checks: []).files)
        XCTAssertNil(RepositoryTotals(files: [1, -1], checks: []).files)
        XCTAssertEqual(RepositoryTotals(files: [], checks: [nil, []]).checks, .noResults)
        XCTAssertEqual(RepositoryTotals(files: [], checks: [nil, ["passed"]]).checks, .incomplete)
        XCTAssertEqual(RepositoryTotals(files: [], checks: [[], ["passed"]]).checks, .incomplete)
        XCTAssertEqual(RepositoryTotals(files: [], checks: [nil, ["failed"]]).checks, .failed)
    }
}
