import Foundation
import GaiaSDK

struct DebuggerDraft: Codable, Equatable, Sendable {
    var runtime = CodeDebugger.Runtime.node
    var mode = "run"
    var path = ""
    var breakpoints = ""

    var lines: [Int]? {
        guard breakpoints.utf8.count <= 640 else { return nil }
        if breakpoints.trimmingCharacters(in: .whitespaces).isEmpty { return [] }
        let entries = breakpoints.split(separator: ",", omittingEmptySubsequences: false)
        let parsed = entries.compactMap { part -> Int? in
            let value = part.trimmingCharacters(in: .whitespaces)
            guard value.first != "0", value.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return Int(value)
        }
        guard parsed.count == entries.count, CodeDebugger.validBreakpoints(parsed) else { return nil }
        return parsed.sorted()
    }

    func launch(in lease: CodeShell) -> CodeDebugger.Action? {
        guard let lines else { return nil }
        let action = CodeDebugger.Action.start(
            runtime, path: path, lines: lines, mode: lease.adapters == nil ? nil : mode)
        return action.allowed(in: lease) ? action : nil
    }

    mutating func reconcile(with adapters: [CodeDebugger.Adapter]) {
        guard let adapter = adapters.first(where: { $0.runtime == runtime }) ?? adapters.first else { return }
        runtime = adapter.runtime
        if !adapter.modes.contains(mode) {
            mode = adapter.modes.contains("run") ? "run" : "test"
        }
    }

    mutating func load(_ snapshot: CodeDebugger) {
        runtime = snapshot.runtime
        path = snapshot.path
        breakpoints = snapshot.breakpoints.map(String.init).joined(separator: ", ")
    }
}
