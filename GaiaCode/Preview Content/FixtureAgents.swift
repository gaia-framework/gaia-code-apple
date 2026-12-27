#if DEBUG
import Foundation

enum FixtureAgents {
    static let enabled = CommandLine.arguments.contains("--fixture-agents")

    static func rows(running: Bool, start: Date) -> [[String: Any]] {
        let update = start.addingTimeInterval(37).ISO8601Format()
        var tests: [String: Any] = [
            "id": "test-review", "name": "Test reviewer", "model": "Focused",
            "task": "Check the calendar tests for time zone and daylight saving coverage.",
            "team": "Calendar review", "updatedAt": update, "status": running ? "running" : "completed"
        ]
        if !running { tests["summary"] = "The tests cover midnight and both clock changes." }
        let review: [String: Any] = [
            "id": "date-audit", "name": "Date reviewer", "model": "Standard",
            "task": "Find out how the week view groups events.",
            "team": "Calendar review", "updatedAt": update, "status": "completed",
            "summary": "The display grouped meetings by **UTC** instead of the viewer’s local day.",
            "context": [
                "inputTokens": 4860, "usableTokens": 12000, "reservedOutputTokens": 4000,
                "windowTokens": 16000, "accuracy": "measured", "at": update
            ] as [String: Any]
        ]
        return [tests, review]
    }
}
#endif
