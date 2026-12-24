import GaiaSDK
import SwiftUI

struct TerminalSheet: View {
    let workspace: CodeWorkspaceClient
    let id: String
    let catalog: CodeCapabilities
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var lease: CodeShell?
    @State private var generation = UUID()
    @State private var input = ""
    @State private var busy = false
    @State private var problem: String?
    @State private var confirming = false
    @FocusState private var focused: Bool

    private var ready: Bool { !busy && problem == nil && lease != nil && phase == .active }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                Label("Temporary snapshot · 5 minutes · No network", systemImage: "clock")
                    .font(.callout.weight(.medium))
                Text("Changes are discarded. Output shows the most recent 32 KB. Detach to return before the session expires.")
                    .font(.caption).foregroundStyle(.secondary)
                if let lease {
                    Text("Revision \(lease.revision.prefix(12))").font(.caption.monospaced())
                }
                transcript
                if let problem {
                    Text(problem).font(.callout).textSelection(.enabled)
                    Button("Reconnect") { Task { await connect() } }.disabled(busy)
                }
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
                        .disabled(!ready)
                    Button("Send", systemImage: "arrow.up.circle.fill") {
                        Task { await send(interrupt: false) }
                    }
                    .labelStyle(.iconOnly)
                    .disabled(!ready || !CodeShell.accepts(input))
                }
                if !CodeShell.accepts(input) { Text("Send one line without control characters.").font(.caption) }
                HStack {
                    Button("Ctrl+C") { Task { await send(interrupt: true) } }
                        .disabled(!ready)
                        .keyboardShortcut(".", modifiers: .command)
                    if busy { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("End terminal", role: .destructive) { confirming = true }
                        .disabled(lease == nil || busy)
                        .confirmationDialog("End the shell and discard its changes?", isPresented: $confirming, titleVisibility: .visible) {
                            Button("End terminal", role: .destructive) { Task { await close() } }
                        }
                }
            }
            .padding()
            .navigationTitle("Terminal")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Detach") { dismiss() }.disabled(busy) } }
            .interactiveDismissDisabled(busy)
            #if os(macOS)
            .frame(minWidth: 640, minHeight: 440)
            #endif
        }
        .task {
            if lease == nil && problem == nil { await connect() }
        }
        .task(id: ready ? generation : nil) {
            if ready { await poll() }
        }
    }

    private var transcript: some View {
        ScrollViewReader { reader in
            ScrollView {
                Text(verbatim: lease?.output ?? "")
                    .textSelection(.enabled)
                    .font(.system(.callout, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(height: 1).id("end")
            }
            .onChange(of: lease?.output) { reader.scrollTo("end", anchor: .bottom) }
            .padding(10)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
        }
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
            lease = opened
            problem = nil
            focused = true
        } catch {
            problem = "The terminal is busy or unavailable. Check the session and try again."
        }
    }

    private func poll() async {
        let token = generation
        do {
            while ready, token == generation, let current = lease {
                try await Task.sleep(for: .seconds(1))
                let updated = try await workspace.readShell(current, sessionID: id)
                guard !Task.isCancelled, token == generation, ready else { return }
                if updated.sequence >= current.sequence { lease = updated }
            }
        } catch {
            if !Task.isCancelled && token == generation { problem = "Connection lost or terminal expired. Reconnect to check the latest output." }
        }
    }

    private func send(interrupt: Bool) async {
        guard ready, let current = lease, interrupt || CodeShell.accepts(input) else { return }
        busy = true
        generation = UUID()
        let line = input
        if !interrupt { input = "" }
        defer { busy = false; focused = true }
        do {
            if interrupt { lease = try await workspace.interrupt(current, sessionID: id) }
            else { lease = try await workspace.sendLine(line, to: current, sessionID: id) }
        } catch {
            problem = "Input wasn’t confirmed. It may have run. Reconnect and check the output before sending more."
        }
    }

    private func close() async {
        guard !busy, let current = lease else { return }
        busy = true
        generation = UUID()
        defer { busy = false }
        do {
            try await workspace.closeShell(current, sessionID: id)
            lease = nil
            dismiss()
        } catch { problem = "Couldn’t confirm closure. Reconnect to check the terminal." }
    }
}
