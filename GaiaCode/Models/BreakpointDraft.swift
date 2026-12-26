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

    fileprivate func matches(_ other: Self) -> Bool {
        guard path == other.path, let lines, lines == other.lines else { return false }
        return lines.allSatisfy { (conditions[$0] ?? "") == (other.conditions[$0] ?? "") }
    }

    func operation(in lease: CodeShell) -> CodeDebugger.Action? {
        guard let lines, let snapshot = lease.debug, !matches(Self(path: path, snapshot: snapshot)) else { return nil }
        let ordered = lines.map { conditions[$0] ?? "" }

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

/// Keep the last confirmed breakpoints separate from the user's in-progress text.
/// A draft can be dirty even when the debugger can't accept it yet.
struct BreakpointEditor {
    var draft = BreakpointDraft()
    private var confirmed = BreakpointDraft()

    var hasEdits: Bool { !draft.matches(confirmed) }

    mutating func open(_ path: String, in snapshot: CodeDebugger, discardingEdits: Bool = false) -> Bool {
        if path == draft.path { return true }
        guard discardingEdits || !hasEdits else { return false }
        confirmed = BreakpointDraft(path: path, snapshot: snapshot)
        draft = confirmed
        return true
    }

    mutating func refresh(from snapshot: CodeDebugger) {
        let latest = BreakpointDraft(path: draft.path, snapshot: snapshot)
        guard latest != confirmed else { return }
        if !hasEdits || draft.matches(latest) { draft = latest }
        confirmed = latest
    }
}
