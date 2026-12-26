import GaiaSDK
import SwiftUI

struct TerminalSheet: View {
    let workspace: CodeWorkspaceClient
    let id: String
    let catalog: CodeCapabilities
    var presented = true
    var detach: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var lease: CodeShell?
    @State private var generation = UUID()
    @State private var input = ""
    @State private var busy = false
    @State private var problem: String?
    @State private var confirming = false
    @State private var debugging = false
    @FocusState private var focused: Bool
    @Environment(\.verticalSizeClass) private var height
    private var compactInput: Bool { focused && height == .compact }

    private var lifetime: String {
        guard let seconds = lease?.idleTimeoutSeconds, seconds > 0 else {
            return "Temporary snapshot · No network"
        }
        let duration = Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated))
        return "Expires after \(duration) idle · No network"
    }

    private var ready: Bool { presented && !busy && problem == nil && lease != nil && phase == .active }

    private var debugOnly: Bool { lease?.debugOnly == true }
    private var showsInput: Bool { lease != nil && !debugging && !debugOnly }
    private var endTitle: String { debugOnly ? "End session" : "End terminal" }

    var body: some View {
        Group {
            if let detach {
                VStack(spacing: 0) {
                    HStack {
                        Button("Detach", action: detach).disabled(busy)
                        Spacer()
                        debuggerButton
                    }
                    .padding(.horizontal)
                    .padding(.top, 8)
                    controls
                }
            } else {
                NavigationStack {
                    controls
                        .navigationTitle(debugOnly ? "Debugger" : "Terminal")
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Detach") { dismiss() }.disabled(busy)
                            }
                            ToolbarItem(placement: .primaryAction) { debuggerButton }
                        }
                        #if os(iOS)
                        .navigationBarTitleDisplayMode(.inline)
                        #endif
                        .interactiveDismissDisabled(busy)
                        #if os(macOS)
                        .frame(minWidth: 640, minHeight: 440)
                        #endif
                }
            }
        }
        .onChange(of: presented) {
            if !presented {
                focused = false
                confirming = false
            }
        }
        // A rapid tab switch must not cancel an in-flight shell open and race
        // its replacement. The separate read loop still stops when hidden.
        .task(id: presented || busy) {
            if presented && lease == nil && problem == nil { await connect() }
        }
        .task(id: ready ? generation : nil) {
            if ready { await poll() }
        }
    }

    @ViewBuilder private var debuggerButton: some View {
        if let lease, !debugOnly, supportsDebugging(lease) {
            Button(debugging ? "Line input" : "Debugger", systemImage: debugging ? "terminal" : "ladybug") {
                debugging.toggle()
                focused = !debugging
            }
            .disabled(busy || lease.debug?.state.active == true)
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: compactInput ? 4 : 10) {
            if !compactInput {
                Label(lifetime, systemImage: "clock")
                    .font(.callout.weight(.medium))
            }
            if !focused {
                Text(
                    debugOnly
                        ? "Debug an isolated copy. End the debugger session before opening a new terminal."
                        : "Changes are discarded. Output shows the most recent 32 KB. Detach to return before expiration."
                )
                .font(.caption).foregroundStyle(.secondary)
            }
            if !focused, let lease {
                Text("Revision \(lease.revision.prefix(12))").font(.caption.monospaced())
            }
            if debugging, let lease, supportsDebugging(lease) {
                DebuggerControls(
                    lease: lease, ready: ready,
                    scope: DebuggerPreferences.Scope(
                        server: workspace.apiRoot, authority: catalog.draftScope, session: id),
                    read: { path in try await source(path, in: lease) },
                    files: { query, direction, page in
                        try await files(query, moving: direction, from: page, in: lease)
                    },
                    send: { action in Task { await debug(action) } }
                )
                .id(lease.id)
            } else if debugOnly {
                Label("No debugger available for this snapshot", systemImage: "ladybug")
            } else if lease == nil && problem == nil {
                ProgressView("Connecting…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                transcript
            }
            if let problem {
                Text(problem).font(.callout).textSelection(.enabled)
                Button("Reconnect") { Task { await connect() } }.disabled(busy)
            }
            if showsInput {
                HStack {
                    TextField("Enter a line", text: $input)
                        .font(.system(.body, design: .monospaced))
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        #if os(iOS)
                            .textInputAutocapitalization(.never)
                        #endif
                        .focused($focused)
                        .onSubmit { Task { await send(interrupt: false) } }
                        .disabled(problem != nil || phase != .active)
                    Button("Send", systemImage: "arrow.up.circle.fill") {
                        Task { await send(interrupt: false) }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderedProminent)
                    .help("Send line")
                    .disabled(!ready || !CodeShell.accepts(input))
                }
                #if os(iOS)
                    .controlSize(compactInput ? .regular : .large)
                #endif
                if !CodeShell.accepts(input) { Text("Send one line without control characters.").font(.caption) }
            }
            HStack {
                if showsInput {
                    Button("Ctrl+C") { Task { await send(interrupt: true) } }
                        .disabled(!ready)
                        .keyboardShortcut(ready && (focused || detach == nil)
                                          ? KeyboardShortcut(".", modifiers: .command) : nil)
                        .accessibilityLabel("Interrupt command")
                        .help("Interrupt command")
                }
                #if os(iOS)
                if showsInput && focused {
                    Button("Hide keyboard", systemImage: "keyboard.chevron.compact.down") { focused = false }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.bordered)
                }
                #endif
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button(endTitle, role: .destructive) { confirming = true }
                    .disabled(lease == nil || busy)
                    .confirmationDialog(
                        "End this session and discard the isolated copy?", isPresented: $confirming,
                        titleVisibility: .visible
                    ) {
                        Button(endTitle, role: .destructive) { Task { await close() } }
                    }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, compactInput ? 4 : 10)
    }

    private var transcript: some View {
        ReadingTimeline(revision: lease?.sequence, showsEndShortcut: true) {
            ScrollView(.horizontal) {
                Text(verbatim: lease?.output ?? "")
                    .textSelection(.enabled)
                    .font(.system(.callout, design: .monospaced))
                    .fixedSize()
                    .padding(.bottom, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel("Terminal output")
    }

    private func connect() async {
        guard !busy else { return }
        busy = true
        generation = UUID()
        defer { busy = false }
        do {
            let session = try await workspace.sessions.detail(id: id)
            try Task.checkCancellation()
            let opened = try await workspace.openShell(in: session, capabilities: catalog)
            if opened.id != lease?.id { input = "" }
            debugging =
                supportsDebugging(opened)
                && (opened.debugOnly == true || debugging || opened.debug?.state.active == true)
            lease = opened
            problem = nil
            // A retained tab must not take focus back from the chat composer
            // when a delayed connection completes.
            focused = detach == nil && presented && !debugging
        } catch is CancellationError {
            return
        } catch {
            problem = "The session is busy or unavailable. Check the session and try again."
        }
    }

    private func poll() async {
        let token = generation
        do {
            while ready, token == generation, let current = lease {
                try await Task.sleep(for: .seconds(1))
                let updated = try await workspace.readShell(current, sessionID: id)
                guard !Task.isCancelled, token == generation, ready else { return }
                if updated.sequence >= current.sequence {
                    lease = updated
                    if !supportsDebugging(updated) {
                        debugging = false
                    } else if updated.debugOnly == true || updated.debug?.state.active == true {
                        debugging = true
                        focused = false
                    }
                }
            }
        } catch {
            if !Task.isCancelled && token == generation {
                problem = "Connection lost or session expired. Reconnect to check the latest output."
            }
        }
    }

    private func supportsDebugging(_ lease: CodeShell) -> Bool {
        !lease.debugAdapters.isEmpty || (lease.dap == true && lease.debug?.state.active == true)
    }

    private func files(
        _ query: String, moving direction: CodeFilePage.Direction, from page: CodeFilePage?, in shell: CodeShell
    ) async throws -> CodeFilePage {
        guard phase == .active, lease?.id == shell.id else { throw NetworkError.invalidResponse }
        let before = try await workspace.sessions.detail(id: id)
        guard before.review?.revision == shell.revision, catalog.allowsShell(before) else {
            throw NetworkError.invalidResponse
        }
        let files = try await workspace.filesPage(id: id, query: query, moving: direction, from: page)
        try Task.checkCancellation()
        let after = try await workspace.sessions.detail(id: id)
        guard after.review?.revision == shell.revision, before.version == after.version,
            catalog.allowsShell(after), phase == .active, lease?.id == shell.id
        else { throw NetworkError.invalidResponse }
        return files
    }

    /// Never present a newer checkout file as the source for an older paused frame.
    private func source(_ path: String, in shell: CodeShell) async throws -> String {
        guard CodeDebugger.validPath(path), phase == .active, lease?.id == shell.id else {
            throw NetworkError.invalidResponse
        }
        let before = try await workspace.sessions.detail(id: id)
        guard before.review?.revision == shell.revision, catalog.allowsShell(before) else {
            throw NetworkError.invalidResponse
        }
        let file = try await workspace.file(id: id, path: path)
        try Task.checkCancellation()
        let after = try await workspace.sessions.detail(id: id)
        guard after.review?.revision == shell.revision, before.version == after.version,
            catalog.allowsShell(after), phase == .active, lease?.id == shell.id
        else { throw NetworkError.invalidResponse }
        return file.content
    }

    private func debug(_ action: CodeDebugger.Action) async {
        guard ready, debugging, let current = lease, action.allowed(in: current) else { return }
        busy = true
        generation = UUID()
        defer { busy = false }
        do {
            lease = try await workspace.debug(action, in: current, sessionID: id)
        } catch {
            problem = "Debugger action unconfirmed. Reconnect to check its state before continuing."
        }
    }

    private func send(interrupt: Bool) async {
        let line = input
        guard ready, showsInput, let current = lease, current.debug?.state.active != true,
            interrupt || CodeShell.accepts(line)
        else { return }
        busy = true
        generation = UUID()
        defer { busy = false }
        do {
            if interrupt {
                lease = try await workspace.interrupt(current, sessionID: id)
            } else {
                lease = try await workspace.sendLine(line, to: current, sessionID: id)
                if input == line { input = "" }
            }
        } catch {
            problem = "Input wasn’t confirmed. It may have run. Reconnect and check the output before sending more."
        }
    }

    private func close() async {
        guard presented, !busy, let current = lease else { return }
        busy = true
        generation = UUID()
        defer { busy = false }
        do {
            try await workspace.closeShell(current, sessionID: id)
            lease = nil
            if let detach { detach() } else { dismiss() }
        } catch { problem = "Couldn’t confirm closure. Reconnect to check the terminal." }
    }
}
