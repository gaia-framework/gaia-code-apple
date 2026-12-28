#if DEBUG
import Foundation

enum FixtureAgents {
    static let enabled = CommandLine.arguments.contains("--fixture-agents")

    static func rows(running: Bool, start: Date) -> [[String: Any]] {
        let update = start.addingTimeInterval(37).ISO8601Format()
        var tests: [String: Any] = [
            "id": "test-review", "name": "Test reviewer", "model": "Focused",
            "task": "Check the calendar tests for time zone and daylight saving coverage.",
            "workspace": "shared",
            "changes": [["path": "Tests/CalendarTests.swift", "additions": 12, "deletions": 1]],
            "team": "Calendar review", "updatedAt": update, "status": running ? "running" : "completed"
        ]
        if !running { tests["summary"] = "The tests cover midnight and both clock changes." }
        var review: [String: Any] = [
            "id": "date-audit", "name": "Date reviewer", "model": "Standard",
            "task": "Find out how the week view groups events.",
            "workspace": "isolated", "integration": "applied",
            "changes": [["path": "Calendar/WeekView.swift", "additions": 3, "deletions": 2]],
            "team": "Calendar review", "updatedAt": update, "status": "completed",
            "summary": "The display grouped meetings by **UTC** instead of the viewer’s local day.",
            "context": [
                "inputTokens": 4860, "usableTokens": 12000, "reservedOutputTokens": 4000,
                "windowTokens": 16000, "accuracy": "measured", "at": update
            ] as [String: Any]
        ]
        if CommandLine.arguments.contains("--fixture-agent-conflict") {
            review["workspace"] = "shared"
            review["integration"] = "conflict"
        }
        return [tests, review]
    }

    static func transcript(_ url: URL, start: Date) throws -> [String: Any] {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let activity = query.first { $0.name == "activity" }?.value
        let cursor = query.first { $0.name == "before" }?.value
        guard activity == "calendar-run", ["test-review", "date-audit"].contains(url.lastPathComponent),
              cursor == nil || cursor == "previous+/page" else { throw URLError(.badURL) }

        func message(_ index: Int, _ role: String, _ text: String) -> [String: String] {
            let date = start.addingTimeInterval(Double(index * 7))
            return ["id": "event-\(index)", "role": role, "text": text, "at": date.ISO8601Format()]
        }

        if url.lastPathComponent == "test-review" {
            return ["messages": [
                message(1, "lead", "Check both clock changes."),
                message(2, "status", "Running the calendar tests.")
            ]]
        }
        if cursor != nil {
            return ["messages": [
                message(1, "lead", "Trace the date grouping logic."),
                message(2, "assistant", "I’ll compare the UTC date with the local day.")
            ]]
        }
        return [
            "before": "previous+/page",
            "messages": [
                message(3, "tool", "Read Calendar/WeekView.swift"),
                message(4, "assistant", "The display grouped meetings by **UTC** instead of the viewer’s local day.")
            ]
        ]
    }
}
#endif
