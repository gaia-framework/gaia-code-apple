import Foundation
import GaiaSDK

struct DebuggerDraft: Codable, Equatable, Sendable {
    var runtime = CodeDebugger.Runtime.node
    var mode = "run"
    var path = ""
    var breakpoints = ""
    var breakpointPath: String?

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
        guard let lines, let adapter = lease.debugAdapter(for: runtime) else { return nil }
        let source = breakpointPath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let separate = !lines.isEmpty && !source.isEmpty && !adapter.breakpointExtensions(entry: path).isEmpty
        let action = CodeDebugger.Action.start(
            runtime, path: path, lines: lines, mode: lease.adapters == nil ? nil : mode,
            breakpointPath: separate ? source : nil)
        return action.allowed(in: lease) ? action : nil
    }

    mutating func selectEntry(_ entry: String, adapter: CodeDebugger.Adapter) {
        guard entry != path, adapter.runtime == runtime, adapter.supports(entry) else { return }
        path = entry
        breakpointPath = nil
        breakpoints = ""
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
        if let point = snapshot.points?.first, snapshot.breakpoints.isEmpty, point.path != snapshot.path {
            breakpointPath = point.path
            let lines = snapshot.points?.filter { $0.path == point.path }.map(\.line) ?? []
            breakpoints = lines.sorted().map(String.init).joined(separator: ", ")
        } else {
            breakpointPath = nil
            breakpoints = snapshot.breakpoints.map(String.init).joined(separator: ", ")
        }
    }
}
