import GaiaSDK

/// Missing reports are never zero changed files or evidence of a passing check.
/// Only workspace checks are comparable across tasks. Hosted checks belong to a PR.
struct RepositoryTotals {
    let files: Int?
    let checks: CodeSession.Review.CheckStatus

    init(files: [Int?], checks: [[String]?]) {
        self.files = Self.total(files)
        self.checks = Self.status(checks)
    }

    private static func total(_ counts: [Int?]) -> Int? {
        var sum = 0
        for count in counts {
            guard let count, count >= 0, count <= Int.max - sum else { return nil }
            sum += count
        }
        return sum
    }

    private static func status(_ checks: [[String]?]) -> CodeSession.Review.CheckStatus {
        let reports = checks.compactMap { $0 }.filter { !$0.isEmpty }
        guard !reports.isEmpty else { return .noResults }
        if reports.contains(where: { $0.contains("failed") }) { return .failed }
        if reports.count == checks.count && reports.allSatisfy({ $0.allSatisfy { $0 == "passed" } }) {
            return .passed
        }
        return .incomplete
    }
}
