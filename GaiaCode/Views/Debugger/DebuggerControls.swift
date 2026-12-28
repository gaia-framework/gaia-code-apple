import GaiaSDK
import SwiftUI

struct DebuggerControls: View {
    let lease: CodeShell
    let ready: Bool
    var scope: DebuggerPreferences.Scope?
    var read: ((String) async throws -> String)?
    var files: DebuggerFilePicker.LoadPage?
    let send: (CodeDebugger.Action) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var controlWidth: CGFloat = 144
    @State private var draft = DebuggerDraft()
    @State private var restored = false
    @State private var saved = false
    @State private var preferenceError = false
    @State private var confirm = false
    @State private var restarting = false
    @State private var pickingEntry = false
    @State private var pickingSource = false

    private var active: Bool { lease.debug?.state.active == true }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !active {
                    launch
                }
                if let snapshot = lease.debug {
                    DebuggerHeading(lease: lease, snapshot: snapshot)
                    if active {
                        controls(snapshot.state)
                        Divider()
                        DebuggerBreakpoints(lease: lease, snapshot: snapshot, read: read, files: files, send: send)
                            .id(snapshot.path)
                    }
                    DebuggerSnapshot(lease: lease, snapshot: snapshot, send: send)
                }
                if preferenceError {
                    Label("Can’t save launch settings on this device. You can still debug.", systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 880, alignment: .leading)
            .frame(maxWidth: .infinity)
            .textFieldStyle(.roundedBorder)
            .autocorrectionDisabled()
            #if os(iOS)
                .textInputAutocapitalization(.never)
            #endif
            .disabled(!ready || !restored)
            .padding(.vertical, 4)
        }
        .scrollDismissesKeyboard(.interactively)
        .task { await restore() }
        .onChange(of: lease.debugAdapters) { draft.reconcile(with: lease.debugAdapters) }
    }

    @ViewBuilder
    private var launch: some View {
        let adapters = lease.debugAdapters
        if restored {
            Picker("Debugger", selection: $draft.runtime) {
                ForEach(adapters) { adapter in
                    Text(verbatim: adapter.label).tag(adapter.runtime)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("debug.language")
            .onChange(of: draft.runtime) { draft.reconcile(with: adapters) }

            if let adapter = lease.debugAdapter(for: draft.runtime) {
                if adapter.modes.contains("test") && adapter.modes.contains("run") {
                    Picker("Launch mode", selection: $draft.mode) {
                        Text("Program").tag("run")
                        Text("Tests").tag("test")
                    }.pickerStyle(.segmented)
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Entry file").font(.subheadline.weight(.medium))
                        Spacer()
                        if let files {
                            browseButton("Browse entry files") { pickingEntry = true }
                                .accessibilityIdentifier("debug.browse.entry")
                                .sheet(isPresented: $pickingEntry) {
                                    DebuggerFilePicker(
                                        title: "Entry file", extensions: adapter.extensions,
                                        selected: draft.path, load: files
                                    ) { draft.selectEntry($0, adapter: adapter) }
                                }
                        }
                    }
                    TextField("Repository-relative path", text: $draft.path)
                        .font(.body.monospaced())
                        .accessibilityLabel("Entry file").accessibilityIdentifier("debug.path")
                    Text(verbatim: adapter.extensions.joined(separator: "  "))
                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                    if !draft.path.isEmpty && !adapter.supports(draft.path) {
                        Text("Check the path and extension for this debugger.").font(.callout)
                    }
                }
            }

            if let adapter = lease.debugAdapter(for: draft.runtime),
                !adapter.breakpointExtensions(entry: draft.path).isEmpty
            {
                sourcePicker(adapter)
            }
            DebuggerLines(text: $draft.breakpoints, valid: draft.lines != nil)
            let actions = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            actions {
                Button("Start debugger", systemImage: "play.fill") { confirm = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(draft.launch(in: lease) == nil)
                    .confirmationDialog(
                        draft.mode == "test" ? "Run these tests in isolation?" : "Run this program in isolation?",
                        isPresented: $confirm, titleVisibility: .visible
                    ) {
                        Button("Start") {
                            guard ready, let action = draft.launch(in: lease) else { return }
                            let profile = draft
                            send(action)
                            Task { await save(profile) }
                        }
                    } message: {
                        Text(verbatim: launchDescription)
                    }
                if saved {
                    Button("Forget settings") {
                        Task { await save(nil) }
                    }
                }
            }
            if scope != nil && !preferenceError {
                Text("The last launch settings for this task stay on this device.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } else {
            ProgressView()
        }
    }

    private var launchDescription: String {
        guard case let .start(_, path, lines, _, source)? = draft.launch(in: lease),
              !lines.isEmpty else { return draft.path }
        return "\(path)\nBreakpoints · \(source ?? path):\(lines.map(String.init).joined(separator: ", "))"
    }

    private func browseButton(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "folder")
                #if os(iOS)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                #endif
        }
        .help(title)
        .accessibilityLabel(title)
    }

    private func sourcePicker(_ adapter: CodeDebugger.Adapter) -> some View {
        let browser = adapter.features.contains("browser")
        let source = draft.breakpointPath ?? ""
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Breakpoint source").font(.subheadline.weight(.medium))
                Spacer()
                if let files {
                    browseButton("Browse breakpoint sources") { pickingSource = true }
                        .accessibilityIdentifier("debug.browse.source")
                        .sheet(isPresented: $pickingSource) {
                            DebuggerFilePicker(
                                title: "Breakpoint source", extensions: adapter.breakpointExtensions(entry: draft.path),
                                selected: trimmed, load: files
                            ) { draft.breakpointPath = $0 }
                        }
                }
            }
            TextField(
                browser ? "src/App.tsx" : "Program.cs",
                text: Binding(
                    get: { draft.breakpointPath ?? "" },
                    set: { draft.breakpointPath = $0.isEmpty ? nil : $0 })
            )
            .font(.body.monospaced())
            .accessibilityLabel("Breakpoint source")
            .accessibilityIdentifier("debug.source")
            if !trimmed.isEmpty && !adapter.acceptsBreakpointSource(trimmed, entry: draft.path) {
                Text(browser ? "Enter a JavaScript or TypeScript source file." : "Enter a C# source file.")
                    .font(.callout)
            } else {
                Text("Optional. Breakpoint lines refer to this file when provided.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func restore() async {
        guard !restored else { return }
        defer { restored = true }
        if let scope {
            do {
                if let profile = try await DebuggerPreferences.shared.load(scope) {
                    draft = profile
                    saved = true
                }
            } catch {
                preferenceError = true
            }
        }
        if let snapshot = lease.debug, snapshot.state.active || !saved {
            draft.load(snapshot)
        }
        draft.reconcile(with: lease.debugAdapters)
    }

    private func save(_ profile: DebuggerDraft?) async {
        guard let scope else { return }
        do {
            try await DebuggerPreferences.shared.save(profile, in: scope)
            saved = profile != nil
            preferenceError = false
            if profile == nil {
                draft = DebuggerDraft()
                draft.reconcile(with: lease.debugAdapters)
            }
        } catch {
            preferenceError = true
        }
    }

    private func controls(_ state: CodeDebugger.State) -> some View {
        let columns = typeSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: controlWidth))]
        return LazyVGrid(columns: columns, spacing: 8) {
            if state == .paused {
                control("Continue", "play.fill", .resume)
                control("Step over", "arrow.turn.up.right", .next)
                control("Step in", "arrow.down.to.line", .stepIn)
                control("Step out", "arrow.up.to.line", .stepOut)
            } else if state == .running {
                control("Pause", "pause.fill", .pause)
            }
            if CodeDebugger.Action.restart.allowed(in: lease) {
                Button {
                    restarting = true
                } label: {
                    Label("Restart", systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
                }
                .confirmationDialog("Stop and run this program again?", isPresented: $restarting) {
                    Button("Restart") { send(.restart) }
                }
            }
            control("Stop", "stop.fill", .stop)
        }
        .buttonStyle(.bordered)
        #if os(iOS)
        .controlSize(.large)
        #endif
    }

    private func control(_ name: String, _ image: String, _ action: CodeDebugger.Action) -> some View {
        Button(role: action == .stop ? .destructive : nil) {
            send(action)
        } label: {
            Label(name, systemImage: image).frame(maxWidth: .infinity)
        }.disabled(!action.allowed(in: lease))
            .help(name)
    }
}

struct DebuggerLines: View {
    @Binding var text: String
    let valid: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Breakpoint lines").font(.subheadline.weight(.medium))
            TextField("3, 12, 25", text: $text)
                .accessibilityLabel("Breakpoint lines").accessibilityIdentifier("debug.lines")
            if valid {
                Text("Optional · Separate line numbers with commas.").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Use up to 64 different lines from 1 to 1,000,000.").font(.callout).foregroundStyle(.orange)
            }
        }
    }
}
