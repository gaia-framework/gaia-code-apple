import GaiaSDK
import SwiftUI

extension CodeDebugger {
    /// Program output can include messages from earlier stops. Use only the current frame.
    var showReleaseLocalsHint: Bool {
        state == .paused && runtime.rawValue == "dotnet-release" && variables.isEmpty && !frames.isEmpty
    }
}

struct DebuggerHeading: View {
    let lease: CodeShell
    let snapshot: CodeDebugger

    private var title: String {
        if let location = snapshot.pausedLocation { return "Paused at line \(location.line)" }
        return snapshot.state.rawValue.capitalized
    }

    var body: some View {
        let name = lease.debugAdapter(for: snapshot.runtime)?.label ?? snapshot.runtime.rawValue
        let path = snapshot.pausedLocation?.path ?? snapshot.path
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: snapshot.state == .paused ? "pause.circle.fill" : "ladybug")
                .font(.headline).accessibilityIdentifier("debug.state")
            Text(verbatim: "\(name) · \(path)")
                .font(.callout.monospaced()).textSelection(.enabled)
                .accessibilityLabel(Text(verbatim: "\(name) · \(path)"))
                .id(path)
            if path != snapshot.path {
                Text(verbatim: "Entry · \(snapshot.path)").font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            if let reason = snapshot.reason, !reason.isEmpty {
                Text(verbatim: reason).font(.callout).foregroundStyle(.secondary)
            }
            if let exception = snapshot.exception, !exception.isEmpty {
                Label(exception, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).textSelection(.enabled).foregroundStyle(.orange)
            }
            if snapshot.state.active {
                let points = snapshot.points?.filter { $0.path == path }.map(\.line) ?? []
                let selected = points.isEmpty && path == snapshot.path ? snapshot.breakpoints : points
                let lines = selected.map(String.init).joined(separator: ", ")
                Label(
                    lines.isEmpty ? "No verified breakpoints in this file" : "Verified lines · \(lines)",
                    systemImage: "scope"
                )
                .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct DebuggerSnapshot: View {
    let lease: CodeShell
    let snapshot: CodeDebugger
    let send: (CodeDebugger.Action) -> Void
    @State private var expression = ""

    private var features: [String] {
        lease.debugAdapter(for: snapshot.runtime)?.features ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if snapshot.state.active && features.contains("exceptions") {
                let label = snapshot.breakOnExceptions == true ? "Pausing on exceptions" : "Exception handling"
                Menu(label, systemImage: "exclamationmark.bubble") {
                    Button("Pause on exceptions") { send(.exceptions(true)) }
                    Button("Resume normal handling") { send(.exceptions(false)) }
                }
                .disabled(!CodeDebugger.Action.exceptions(true).allowed(in: lease))
            }
            if snapshot.state.active && features.contains("browser") {
                BrowserInspector(lease: lease, snapshot: snapshot, send: send)
            }
            if snapshot.state == .paused {
                threads
                stack
                variables
                if features.contains("watches") {
                    watches
                }
                if let expanded = snapshot.expanded, !expanded.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Selected variable").font(.subheadline.weight(.medium))
                        variableRows(expanded)
                    }
                }
            }
            if !snapshot.output.isEmpty {
                DisclosureGroup("Debug output") {
                    Text(verbatim: snapshot.output).font(.callout.monospaced()).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    @ViewBuilder
    private var threads: some View {
        if features.contains("threads"), let threads = snapshot.threads, !threads.isEmpty {
            Menu {
                ForEach(threads) { thread in
                    Button {
                        send(.thread(thread.id))
                    } label: {
                        if snapshot.threadId == thread.id {
                            Label(thread.name, systemImage: "checkmark")
                        } else {
                            Text(verbatim: thread.name)
                        }
                    }
                    .disabled(!CodeDebugger.Action.thread(thread.id).allowed(in: lease))
                }
            } label: {
                let name = threads.first { $0.id == snapshot.threadId }?.name ?? "Select thread"
                Label(name, systemImage: "point.3.connected.trianglepath.dotted")
            }
        }
    }

    private var stack: some View {
        DisclosureGroup("Stack (\(snapshot.frames.count))") {
            ForEach(snapshot.frames.indices, id: \.self) { index in
                let frame = snapshot.frames[index]
                let description = Text(verbatim: "\(frame.name) · \(frame.path):\(frame.line)")
                    .font(.callout.monospaced()).frame(maxWidth: .infinity, alignment: .leading)
                if let id = frame.id, CodeDebugger.Action.frame(id).allowed(in: lease) {
                    Button {
                        send(.frame(id))
                    } label: {
                        HStack {
                            description
                            if id == snapshot.frameId { Image(systemName: "checkmark") }
                        }.padding(.vertical, 5).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(id == snapshot.frameId ? "Selected" : "")
                } else {
                    description.textSelection(.enabled)
                }
            }
        }
    }

    @ViewBuilder
    private var variables: some View {
        if snapshot.showReleaseLocalsHint {
            VStack(alignment: .leading, spacing: 6) {
                Text("Variables").font(.subheadline.weight(.medium))
                Label(
                    "Release builds can optimize away local variables. Try .NET · Debug to inspect them.",
                    systemImage: "info.circle"
                )
                .foregroundStyle(.secondary)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("debug.locals.releaseHint")
            }
        } else {
            DisclosureGroup("Variables (\(snapshot.variables.count))") {
                variableRows(snapshot.variables)
            }
        }
    }

    private var watches: some View {
        let action = CodeDebugger.Action.watch(expression)
        let exists = snapshot.watches?.contains { $0.name == expression } == true
        return DisclosureGroup("Watches (\(snapshot.watches?.count ?? 0))") {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    TextField("Variable path", text: $expression)
                        .accessibilityLabel("Watch variable path")
                        .accessibilityIdentifier("debug.watch")
                    Button(exists ? "Remove" : "Watch") {
                        send(action)
                    }.disabled(!action.allowed(in: lease))
                }
                Text("Watch up to eight variable paths, such as cart.total.")
                    .font(.caption).foregroundStyle(.secondary)
                variableRows(snapshot.watches ?? [], removable: true)
            }
        }
    }

    private func variableRows(_ entries: [CodeDebugger.Variable], removable: Bool = false) -> some View {
        ForEach(entries.indices, id: \.self) { index in
            let entry = entries[index]
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: "\(entry.name) = \(entry.value)")
                    .font(.callout.monospaced()).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let reference = entry.reference, CodeDebugger.Action.expand(reference).allowed(in: lease) {
                    Button("Inspect") { send(.expand(reference)) }
                        .accessibilityLabel("Inspect \(entry.name)")
                }
                if removable {
                    Button("Remove watch", systemImage: "minus.circle") { send(.watch(entry.name)) }
                        .labelStyle(.iconOnly)
                        .accessibilityLabel("Remove watch for \(entry.name)")
                }
            }.padding(.vertical, 3)
        }
    }
}
