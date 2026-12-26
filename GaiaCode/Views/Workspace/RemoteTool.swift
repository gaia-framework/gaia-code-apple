import GaiaCodeReview
import GaiaSDK
import SwiftUI

struct RemoteTool: View {
    let workspace: CodeWorkspaceClient
    let id: String
    let catalog: CodeCapabilities
    let tool: Tool
    @Environment(\.dismiss) private var dismiss
    @State private var snapshot: CodeSession?
    let files: SessionFiles
    var inline = false
    var presented = true
    let openFile: (String, CodeSession) -> Void
    @StateObject private var mergeBrowser = CodeFileBrowser()
    @State private var merge: CodeMergePreview?
    @State private var command = ""
    @FocusState private var editingCommand: Bool
    @State private var result: CodeCommandResult?
    @State private var busy = false
    @State private var problem: String?
    @State private var confirmRun = false
    @State private var needsRefresh = false

    var body: some View {
        Group {
            if inline && tool == .command {
                browserPane
            } else {
                NavigationStack {
                    Group {
                        if let snapshot, tool == .rebase, !needsRefresh {
                            RebaseView(
                                model: RebaseViewModel(workspace: workspace, task: snapshot, catalog: catalog),
                                branch: catalog.targets.first { $0.id == snapshot.targetId }?.branch ?? "target",
                                close: { dismiss() })
                        } else if let snapshot, let merge {
                            MergeResolutionView(
                                preview: merge, expired: needsRefresh, back: { self.merge = nil },
                                close: { dismiss() }
                            ) { content, requestID in
                                _ = try await workspace.saveMerge(
                                    merge, content: content, in: snapshot,
                                    capabilities: catalog, requestId: requestID)
                            }
                        } else {
                            browserPane
                        }
                    }
                    #if os(iOS)
                        .navigationBarTitleDisplayMode(.inline)
                    #else
                        .frame(minWidth: tool == .merge ? 740 : 680, idealWidth: 920, minHeight: 500, idealHeight: 640)
                    #endif
                }
            }
        }
        .onChange(of: presented) {
            if !presented {
                editingCommand = false
                confirmRun = false
            }
        }
        .task(id: presented || busy) {
            if presented && snapshot == nil { await load() }
        }
        .task(id: workspace.expiresAt) {
            guard let expiry = workspace.expiration else { return }
            while expiry > Date(), !Task.isCancelled {
                try? await Task.sleep(for: .seconds(min(3600, max(0, expiry.timeIntervalSinceNow))))
            }
            if !Task.isCancelled {
                problem = "Pairing expired. Close this window and pair again."
                needsRefresh = true
            }
        }
    }

    private func location(_ snapshot: CodeSession) -> some View {
        Label(
            "\(snapshot.repository) / \(snapshot.branch) · \(snapshot.host)",
            systemImage: "arrow.triangle.branch"
        ).foregroundStyle(.secondary).font(.callout)
    }

    private var browserPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let snapshot, tool != .command {
                location(snapshot).lineLimit(2).truncationMode(.middle)
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                if snapshot == nil && !needsRefresh {
                    Button("Retry", systemImage: "arrow.clockwise") { Task { await load() } }
                        .buttonStyle(.bordered).disabled(busy)
                }
            }
            if let snapshot, catalog.allowsEditing(snapshot) {
                if tool == .extensions && !needsRefresh {
                    GuestExtensionsView(
                        options: catalog.extensions(for: snapshot),
                        revision: snapshot.review?.revision ?? ""
                    ) { item in
                        guard !busy && !needsRefresh else { throw NetworkError.invalidResponse }
                        busy = true
                        defer { busy = false }
                        return try await workspace.runExtension(
                            item, in: snapshot, capabilities: catalog, requestId: UUID())
                    }
                } else if (tool == .files || tool == .merge) && !needsRefresh {
                    if tool == .merge {
                        Text("Choose one file to compare with the configured source branch.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    CodeFileList(browser: tool == .files ? files.browser : mergeBrowser, workspace: workspace, session: id) { path in
                        if tool == .files {
                            guard !needsRefresh else { return }
                            openFile(path, snapshot)
                            dismiss()
                        } else { Task { await openMerge(path) } }
                    }.disabled(busy)
                } else if tool == .command && catalog.allowsCommand(snapshot) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            location(snapshot)
                            console(snapshot)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
            }
            if busy { ProgressView("Waiting for GAIA…") }
            Spacer(minLength: 0)
        }
        .padding()
        .navigationTitle(inline ? "Session" : tool.rawValue)
        .toolbar {
            if !inline {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.disabled(busy) }
            }
        }
        .interactiveDismissDisabled(busy)
    }

    @ViewBuilder private func console(_ snapshot: CodeSession) -> some View {
        Label("One isolated command · 30 seconds · No network", systemImage: "lock.shield")
            .font(.callout).foregroundStyle(.secondary)
        TextField("Command", text: $command, axis: .vertical)
            .font(.system(.body, design: .monospaced)).lineLimit(3...6)
            .textFieldStyle(.roundedBorder)
            .focused($editingCommand)
            .autocorrectionDisabled()
            #if os(iOS)
                .textInputAutocapitalization(.never)
            #endif
            .disabled(busy || needsRefresh)
        HStack {
            Button("Run command", systemImage: "play.fill") {
                editingCommand = false
                confirmRun = true
            }
            .buttonStyle(.borderedProminent)
            .disabled(command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy || needsRefresh)
            #if os(iOS)
            if editingCommand {
                Spacer()
                Button("Hide keyboard", systemImage: "keyboard.chevron.compact.down") {
                    editingCommand = false
                }
                .buttonStyle(.bordered).labelStyle(.iconOnly)
            }
            #endif
        }
        .confirmationDialog(
            "Run this command on \(snapshot.host)?", isPresented: $confirmRun, titleVisibility: .visible
        ) {
            Button("Run once") { Task { await run(in: snapshot) } }
        } message: {
            Text(verbatim: command)
        }
        if let result {
            Text("Exit code \(result.exitCode)").font(.headline)
            ScrollView(.horizontal) {
                Text(verbatim: result.output).fixedSize().font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
            }
            .padding(12)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityLabel("Command output")
        }
    }

    private func load() async {
        guard !busy, !needsRefresh else { return }
        busy = true
        problem = nil
        defer { busy = false }
        do {
            let session = try await workspace.sessions.detail(id: id)
            guard !Task.isCancelled, !needsRefresh, session.id == id else { return }
            if tool == .command && !catalog.allowsCommand(session) {
                problem = "This host only supports approved checks."
                return
            }
            guard catalog.allowsEditing(session) else {
                problem = "Open this tool once the session is ready for review."
                return
            }
            if (tool == .rebase && !catalog.allowsRebase(session))
                || (tool == .extensions && catalog.extensions(for: session).isEmpty)
                || (tool == .merge && (catalog.mergePreview != true || !catalog.allowsManagedReview(session)))
            {
                problem = "This tool is unavailable. Close and refresh the task."
                return
            }
            if tool == .files { files.prepareBrowser(version: session.version) }
            snapshot = session
        } catch { problem = "Couldn’t open this workspace. Check your access and try again." }
    }

    private func openMerge(_ path: String) async {
        guard let snapshot, tool == .merge, !busy, !needsRefresh else { return }
        busy = true
        defer { busy = false }
        do {
            let result = try await workspace.mergePreview(path: path, in: snapshot, capabilities: catalog)
            guard !Task.isCancelled, !needsRefresh else { return }
            merge = result
            problem = nil
        } catch {
            if !Task.isCancelled && !needsRefresh { problem = "Couldn’t open this file. Choose the file to retry." }
        }
    }

    private func run(in snapshot: CodeSession) async {
        guard presented, !busy && !needsRefresh else { return }
        busy = true
        result = nil
        defer { busy = false }
        do {
            let receipt = try await workspace.run(command, in: snapshot, capabilities: catalog, requestId: UUID())
            result = receipt
            self.snapshot = receipt.session
            command = ""
        } catch {
            problem = "No receipt. The command may have run. Close and review the latest session before deciding again."
            needsRefresh = true
        }
    }
}
