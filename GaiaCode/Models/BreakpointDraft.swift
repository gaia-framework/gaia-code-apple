import Foundation
import GaiaSDK

/// Breakpoints are replaced per file. Preserve the association between each
/// line and its condition when the editor sorts or deletes line numbers.
struct BreakpointDraft: Equatable {
    var path = ""
    var numbers = ""
    var conditions: [Int: String] = [:]

    init() {}

    init(path: String, snapshot: CodeDebugger) {
        self.path = path
        let points = (snapshot.points ?? []).filter { $0.path == path }
        let lines = points.isEmpty && path == snapshot.path ? snapshot.breakpoints : points.map(\.line)
        numbers = lines.sorted().map(String.init).joined(separator: ", ")
        for point in points {
            if let value = point.condition, !value.isEmpty { conditions[point.line] = value }
        }
    }

    var lines: [Int]? { DebuggerDraft(breakpoints: numbers).lines }

    func operation(in lease: CodeShell) -> CodeDebugger.Action? {
        guard let lines, let snapshot = lease.debug else { return nil }
        let existing = Self(path: path, snapshot: snapshot)
        let ordered = lines.map { conditions[$0] ?? "" }
        guard existing.lines != lines || lines.map({ existing.conditions[$0] ?? "" }) != ordered else {
            return nil
        }

        let action: CodeDebugger.Action
        if lease.adapters == nil {
            guard path == snapshot.path else { return nil }
            action = .breakpoints(lines)
        } else {
            action = .fileBreakpoints(path: path, lines: lines, conditions: ordered)
        }
        return action.allowed(in: lease) ? action : nil
    }

    mutating func toggle(_ line: Int) {
        guard var lines else { return }
        if let index = lines.firstIndex(of: line) {
            lines.remove(at: index)
            conditions[line] = nil
        } else {
            guard lines.count < 64 else { return }
            lines.append(line)
        }
        numbers = lines.sorted().map(String.init).joined(separator: ", ")
    }
}
