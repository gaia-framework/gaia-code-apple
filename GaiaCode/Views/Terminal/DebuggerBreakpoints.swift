import GaiaSDK
import SwiftUI

struct DebuggerBreakpoints: View {
    let lease: CodeShell
    let snapshot: CodeDebugger
    let read: ((String) async throws -> String)?
    var files: DebuggerFilePicker.LoadPage?
    let send: (CodeDebugger.Action) -> Void

    @State private var draft = BreakpointDraft()
    @State private var path = ""
    @State private var sourceVisible = false
    @State private var editorVisible = false
    @State private var picking = false

    private var paths: [String] {
        let all = [snapshot.path] + (snapshot.points ?? []).map(\.path) + snapshot.frames.map(\.path)
        return Set(all.filter(CodeDebugger.validPath)).sorted()
    }

    private var line: Int? {
        guard let location = snapshot.pausedLocation, location.path == draft.path else { return nil }
        return location.line
    }

    private var preferredPath: String {
        snapshot.pausedLocation?.path ?? snapshot.points?.first?.path ?? snapshot.path
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if lease.adapters == nil {
                editor
            } else {
                DisclosureGroup("Breakpoints and source", isExpanded: $editorVisible) {
                    VStack(alignment: .leading, spacing: 10) {
                        fileChooser
                        if let read {
                            DisclosureGroup("Reviewed source", isExpanded: $sourceVisible) {
                                if sourceVisible {
                                    DebuggerSource(draft: $draft, line: line, read: read)
                                        .id(draft.path)
                                }
                            }
                        }
                        editor
                    }.padding(.vertical, 8)
                }
            }
        }
        .onAppear { select(lease.adapters == nil ? snapshot.path : preferredPath) }
        .onChange(of: snapshot.pausedLocation?.path) {
            guard let current = snapshot.pausedLocation, lease.adapters != nil,
                path == draft.path, draft == BreakpointDraft(path: draft.path, snapshot: snapshot)
            else { return }
            select(current.path)
        }
        .onChange(of: snapshot.points) { select(draft.path) }
        .onChange(of: snapshot.breakpoints) {
            if snapshot.points == nil { select(snapshot.path) }
        }
    }

    private var fileChooser: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Menu("File", systemImage: "doc") {
                    if files != nil {
                        Button("Browse source files", systemImage: "folder") { picking = true }
                        Divider()
                    }
                    ForEach(paths, id: \.self) { name in
                        Button(name) { select(name) }
                    }
                }
                .sheet(isPresented: $picking) {
                    if let files {
                        DebuggerFilePicker(
                            title: "Source file", extensions: [], selected: draft.path,
                            load: files, choose: select)
                    }
                }
                TextField("Relative file path", text: $path).font(.callout.monospaced())
                    .accessibilityLabel("Breakpoint file")
                Button("Open") { select(path) }
                    .disabled(!CodeDebugger.validPath(path) || draft.path == path)
            }
            Text(verbatim: "Editing · \(draft.path)").font(.caption.monospaced()).foregroundStyle(.secondary)
            if draft.path != path {
                Text("Opening another file discards unapplied breakpoint edits.").font(.caption)
            }
        }
    }

    private var editor: some View {
        let operation = draft.operation(in: lease)
        return VStack(alignment: .leading, spacing: 8) {
            DebuggerLines(text: $draft.numbers, valid: draft.lines != nil)
            if lease.debugAdapter(for: snapshot.runtime)?.features.contains("conditional") == true,
                let lines = draft.lines, !lines.isEmpty
            {
                DisclosureGroup("Conditions") {
                    Text("Compare one variable with a value, for example count == 3.")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(lines, id: \.self) { number in
                        HStack {
                            Text("\(number)").monospacedDigit()
                            TextField(
                                "Always", text: Binding(
                                    get: { draft.conditions[number] ?? "" },
                                    set: { draft.conditions[number] = $0 }
                                )
                            ).accessibilityLabel("Condition for line \(number)")
                            if !CodeDebugger.validCondition(draft.conditions[number] ?? "") {
                                Image(systemName: "exclamationmark.triangle")
                                    .accessibilityLabel("Invalid condition").foregroundStyle(.orange)
                            }
                        }
                    }
                }
            }
            Button(draft.lines?.isEmpty == true ? "Clear breakpoints" : "Set breakpoints") {
                if let operation { send(operation) }
            }
            .buttonStyle(.bordered)
            .disabled(operation == nil || path != draft.path)
        }
    }

    private func select(_ file: String) {
        path = file
        draft = BreakpointDraft(path: file, snapshot: snapshot)
    }
}

private struct DebuggerSource: View {
    @Binding var draft: BreakpointDraft
    let line: Int?
    let read: (String) async throws -> String
    @State private var source: [String]?
    @State private var failed = false

    var body: some View {
        Group {
            if let source {
                Text("Select a line number, then apply your breakpoints.")
                    .font(.caption).foregroundStyle(.secondary)
                ScrollViewReader { proxy in
                    ScrollView([.horizontal, .vertical]) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(source.indices, id: \.self) { index in
                                row(index + 1, text: source[index]).id(index + 1)
                            }
                        }
                    }
                    .frame(height: 182)
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
                    .onChange(of: line, initial: true) {
                        if let line { proxy.scrollTo(line, anchor: .center) }
                    }
                }
            } else if failed {
                Text("Reviewed source unavailable. Check the file path and snapshot revision.").font(.callout)
            } else {
                ProgressView()
            }
        }
        .task {
            do {
                let content = try await read(draft.path)
                try Task.checkCancellation()
                source = content.components(separatedBy: "\n")
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

    private func row(_ number: Int, text: String) -> some View {
        let selected = draft.lines?.contains(number) == true
        return HStack(spacing: 8) {
            Button {
                draft.toggle(number)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "circle.fill").foregroundStyle(.red).opacity(selected ? 1 : 0)
                    Text("\(number)")
                }
                .frame(minWidth: 54, minHeight: 30, alignment: .trailing)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(selected ? "Remove line \(number)" : "Add line \(number)")
            Text(verbatim: text).textSelection(.enabled)
        }
        .font(.caption.monospaced())
        .background(line == number ? Color.orange.opacity(0.22) : Color.clear)
    }
}
