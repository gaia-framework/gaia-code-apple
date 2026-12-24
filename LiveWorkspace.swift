import GaiaCodeReview
import GaiaSDK
import SwiftUI

struct CodeHome: View {
    @State private var workspace: CodeWorkspaceClient?
    @State private var pairing = false
    @State private var logoutUnconfirmed = false

    var body: some View {
        Group {
            if let workspace {
                SessionBrowser(workspace: workspace, renew: {
                    self.workspace = nil
                    pairing = true
                }) { revoked in
                    self.workspace = nil
                    logoutUnconfirmed = !revoked
                }
            } else {
                Workbench { pairing = true }
            }
        }
        .sheet(isPresented: $pairing) {
            PairingForm {
                workspace = $0
                pairing = false
            }
        }
        .alert("Disconnected on this device", isPresented: $logoutUnconfirmed) {
            Button("OK") {}
        } message: {
            Text("GAIA couldn’t confirm server revocation. Access may remain valid until expiration.")
        }
    }
}

private struct PairingForm: View {
    let paired: (CodeWorkspaceClient) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var code = ""
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("GAIA server") {
                    TextField("https://gaia.example.com/api/v1", text: $address)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .keyboardType(.URL).textInputAutocapitalization(.never)
                        #endif
                    SecureField("Pairing code", text: $code)
                        .privacySensitive()
                    Text("In Assistant, open More → Code preview → Pair GAIA Code. Enter the one-time code only for the server that issued it.")
                        .foregroundStyle(.secondary).font(.callout)
                }
                if let failure { Text(failure) }
                if busy { ProgressView("Pairing…") }
                else {
                    Button("Connect") { Task { await connect() } }
                        .buttonStyle(.borderedProminent).disabled(address.isEmpty || code.isEmpty)
                }
            }
            .disabled(busy)
            .formStyle(.grouped)
            .navigationTitle("Pair with GAIA")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) } }
            .interactiveDismissDisabled(busy)
            #if os(macOS)
            .frame(width: 490, height: 350)
            #endif
        }
    }

    private func connect() async {
        guard !busy else { return }
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              let endpoint = try? CodeWorkspaceClient.checkedEndpoint(url) else {
            failure = "Enter an HTTPS API address ending in /api/v1. Localhost may use HTTP."
            return
        }
        busy = true
        failure = nil
        defer { busy = false; code = "" }
        do {
            paired(try await CodeWorkspaceClient.pair(endpoint: endpoint, code: code.trimmingCharacters(in: .whitespacesAndNewlines)))
        } catch {
            failure = "Pairing failed. Verify the server and request a fresh code."
        }
    }
}

private struct SessionBrowser: View {
    let workspace: CodeWorkspaceClient
    let renew: () -> Void
    let disconnected: (Bool) -> Void

    @Environment(\.scenePhase) private var phase
    @State private var catalog: CodeCapabilities?
    @State private var items: [CodeSession] = []
    @State private var nextPage: String?
    @State private var selected: String?
    @State private var creating = false
    @State private var signingOut = false
    @State private var confirmLogout = false
    @State private var failed = false
    @State private var renewalRequired = false
    @State private var toolPresented = false
    @State private var generation = UUID()
    @State private var refreshID = UUID()
    @State private var filter = ""
    @Environment(\.horizontalSizeClass) private var width
    @State private var visibility: NavigationSplitViewVisibility = .all
    #if os(macOS)
    @Environment(\.self) private var styles
    #endif

    private var visible: [CodeSession] {
        items.filter { item in
            filter.isEmpty || [item.title, item.repository, item.branch, item.host, item.model].contains { $0.localizedStandardContains(filter) }
        }
    }

    private var sidebar: some View {
            List {
                if renewalRequired {
                    Label("Pairing expired or revoked. Pair again to open your sessions.", systemImage: "lock")
                    Button("Pair again", systemImage: "link", action: renew)
                } else if failed {
                    Text(catalog == nil ? "Sessions unavailable. Check the server or pair again." : "Couldn’t refresh. Showing the previous list.")
                    Button("Retry") { Task { await load() } }
                } else if catalog == nil { ProgressView("Loading…") }
                else if items.isEmpty { Text("No sessions yet").foregroundStyle(.secondary) }
                if let catalog, catalog.canCreate && !catalog.targets.isEmpty {
                    Button("New session", systemImage: "square.and.pencil") { creating = true }
                        .keyboardShortcut("n", modifiers: [.command, .shift])
                }
                if let catalog {
                    CodeRoutinesButton(api: workspace.sessions, catalog: catalog) { result in
                        items.removeAll { $0.id == result.id }
                        items.insert(result, at: 0)
                        selected = result.id
                    }
                    OpenSharedSession(api: workspace.sessions) { item in
                        if let index = items.firstIndex(where: { $0.id == item.id }) {
                            if item.supersedes(items[index]) { items[index] = item }
                        } else {
                            items.insert(item, at: 0)
                        }
                        selected = item.id
                    }
                    SessionOrganizer(api: workspace.sessions, items: visible, projects: catalog.projects == true, archive: catalog.archive == true,
                                     refreshID: refreshID, selectedID: selected) { item in
                        selected = item.id
                    }
                    if visible.isEmpty && !filter.isEmpty { ContentUnavailableView.search(text: filter) }
                    OlderSessions(api: workspace.sessions, items: $items, cursor: $nextPage).id(generation)
                }
            }
            .privacySensitive()
            .searchable(text: $filter, prompt: "Search sessions")
            .navigationSplitViewColumnWidth(min: 256, ideal: 282, max: 360)
            .navigationTitle("GAIA Code")
            .refreshable { await load() }
            .toolbar {
                Menu("Session options", systemImage: "ellipsis") {
                    Button("Refresh", systemImage: "arrow.clockwise") { Task { await load() } }
                        .keyboardShortcut("r")
                    Divider()
                    Button("Disconnect", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { confirmLogout = true }
                        .disabled(renewalRequired)
                }
                .confirmationDialog("Disconnect and revoke this window’s access?", isPresented: $confirmLogout,
                                    titleVisibility: .visible) {
                    Button("Disconnect", role: .destructive) { Task { await disconnect() } }
                }
            }
    }

    private var detail: some View {
        Group {
            if let selected, let catalog {
                SessionDetail(workspace: workspace, id: selected, catalog: catalog, visibility: $visibility,
                              toolPresented: $toolPresented, refreshID: refreshID, refresh: load) { version in
                    if let index = items.firstIndex(where: { $0.id == version.id }), version.supersedes(items[index]) {
                        items[index] = version
                    }
                }.id(selected).privacySensitive()
            } else {
                ContentUnavailableView("Select a session", systemImage: "chevron.left.forwardslash.chevron.right",
                    description: Text("Open a task to inspect changes and run checks."))
            }
        }
    }

    var body: some View {
        Group {
            if width == .compact {
                NavigationStack {
                    sidebar.navigationDestination(item: $selected) { _ in detail }
                }
            } else {
                NavigationSplitView(columnVisibility: $visibility) {
                    // Keep the sidebar opaque. The system edge extension can
                    // mirror adjacent diff text beneath a translucent list.
                    sidebar
                        #if os(iOS)
                        .listStyle(.sidebar)
                        .scrollContentBackground(.hidden)
                        .background(Color(uiColor: .secondarySystemGroupedBackground).ignoresSafeArea())
                        #else
                        // Resolve colors from the window before entering the
                        // sidebar's separate vibrancy environment.
                        .listStyle(.inset)
                        .buttonStyle(.borderless)
                        .foregroundStyle(Color(Color.primary.resolve(in: styles)))
                        .tint(Color(Color.accentColor.resolve(in: styles)))
                        .environment(\.colorScheme, styles.colorScheme)
                        .scrollContentBackground(.hidden)
                        .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
                        #endif
                } detail: {
                    if #available(iOS 26, macOS 26, *) {
                        detail.backgroundExtensionEffect(isEnabled: false)
                    } else {
                        detail
                    }
                }
                .navigationSplitViewStyle(.balanced)
            }
        }
        .disabled(signingOut)
        .task(id: phase) {
            guard phase == .active else { return }
            if !toolPresented { await load() }
            guard !Task.isCancelled, let expiration = workspace.expiration else { return }
            while expiration > Date(), !Task.isCancelled {
                try? await Task.sleep(for: .seconds(min(3600, max(0, expiration.timeIntervalSinceNow))))
            }
            if !Task.isCancelled && !toolPresented { expire() }
        }
        .sheet(isPresented: $creating) {
            if let catalog {
                CodePrompt(api: workspace.sessions, targets: catalog.targets, item: nil, model: catalog.model,
                           models: catalog.selectableModels) { result in
                    creating = false
                    if let result {
                        items.removeAll { $0.id == result.id }
                        items.insert(result, at: 0)
                        selected = result.id
                    }
                    Task { await load() }
                }
            }
        }
    }

    private func expire() {
        generation = UUID()
        items = []
        catalog = nil
        selected = nil
        nextPage = nil
        creating = false
        renewalRequired = true
    }

    private func load() async {
        if let expiry = workspace.expiration, expiry <= Date() { expire(); return }
        let token = UUID()
        generation = token
        let opening = selected
        do {
            let current = try await workspace.sessions.capabilities()
            guard current.available else { throw NetworkError.httpError(statusCode: 403, message: nil) }
            let page = try await workspace.sessions.page()
            var list = page.appending(to: [])
            if let selected, !list.contains(where: { $0.id == selected }) {
                do { list.append(try await workspace.sessions.detail(id: selected)) }
                catch { if Self.unauthenticated(error) || !Self.denied(error) { throw error } }
            }
            guard token == generation && !Task.isCancelled else { return }
            let previous = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
            for index in list.indices {
                if let latest = previous[list[index].id], latest.supersedes(list[index]) { list[index] = latest }
            }
            items = list
            nextPage = page.next
            if opening == selected && !list.contains(where: { $0.id == selected }) { selected = nil }
            catalog = current
            refreshID = token
            failed = false
            renewalRequired = false
        } catch {
            guard token == generation && !Task.isCancelled else { return }
            if Self.unauthenticated(error) { expire(); return }
            if Self.denied(error) {
                items = []
                nextPage = nil
                selected = nil
                catalog = nil
            }
            failed = true
        }
    }

    private static func unauthenticated(_ error: Error) -> Bool {
        switch error {
        case NetworkError.missingBearerToken, NetworkError.httpError(401, _), NetworkError.apiError(401, _, _): true
        default: false
        }
    }

    private static func denied(_ error: Error) -> Bool {
        switch error {
        case NetworkError.httpError(let code, _), NetworkError.apiError(let code, _, _): [401,403,404].contains(code)
        default: error is CancellationError
        }
    }

    private func disconnect() async {
        guard !signingOut else { return }
        signingOut = true
        do {
            try await workspace.logout()
            disconnected(true)
        } catch {
            disconnected(false)
        }
    }
}

private enum Tool: String, Identifiable {
    case files = "Files"
    case command = "Run command"
    case shell = "Terminal"
    var id: String { rawValue }
}

private struct SessionDetail: View {
    let workspace: CodeWorkspaceClient
    let id: String
    let catalog: CodeCapabilities
    @Binding var visibility: NavigationSplitViewVisibility
    @Binding var toolPresented: Bool
    let refreshID: UUID
    let refresh: () async -> Void
    let changed: (CodeSession) -> Void
    @State private var tool: Tool?
    @State private var tab = Pane.changes
    @State private var session: CodeSession?
    @StateObject private var discussion = SideDiscussionViewModel()
    @Environment(\.horizontalSizeClass) private var width
    private enum Pane { case changes, history, side }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Picker("Session pane", selection: $tab) {
                    Label("Changes", systemImage: "doc.on.doc").tag(Pane.changes)
                    Label("Activity", systemImage: "clock").tag(Pane.history)
                    if catalog.sideChat == true {
                        Label("Discuss", systemImage: "text.bubble").tag(Pane.side)
                    }
                }
                .pickerStyle(.segmented).labelsHidden()
                if width != .compact {
                    Button(visibility == .detailOnly ? "Show sidebar" : "Expand pane",
                           systemImage: visibility == .detailOnly ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                        withAnimation { visibility = visibility == .detailOnly ? .all : .detailOnly }
                    }.labelStyle(.iconOnly).keyboardShortcut("0")
                }
            }
            .padding(.horizontal).padding(.vertical, 9)
            #if os(macOS)
            .frame(maxWidth: .infinity)
            #endif
            Divider()
            ZStack {
                CodeReviewView(api: workspace.sessions, id: id, catalog: catalog, workspace: workspace, refreshID: refreshID, sessionChanged: { item in
                    session = item
                    if let item { changed(item) }
                })
                .opacity(tab == .changes || session == nil ? 1 : 0)
                .allowsHitTesting(tab == .changes || session == nil).accessibilityHidden(tab != .changes && session != nil)
                if tab == .history, let session { SessionHistory(item: session) }
                if tab == .side, catalog.sideChat == true, session != nil {
                    SideDiscussion(api: workspace.sessions, id: id, model: discussion)
                }
            }
        }
            #if os(macOS)
            .background(Color(nsColor: .windowBackgroundColor))
            #endif
            .toolbar {
                if let session, catalog.allowsEditing(session) {
                    Button("Files", systemImage: "folder") { tool = .files }
                        .keyboardShortcut("o")
                    if catalog.allowsCommand(session) {
                        let shell = catalog.allowsShell(session)
                        Button(shell ? "Terminal" : "Run command", systemImage: "terminal") {
                            tool = shell ? .shell : .command
                        }.keyboardShortcut("`")
                    }
                }
            }
            .onChange(of: tool?.id) { toolPresented = tool != nil }
            .sheet(item: $tool, onDismiss: {
                toolPresented = false
                Task { await refresh() }
            }) { choice in
                if choice == .shell {
                    TerminalSheet(workspace: workspace, id: id, catalog: catalog)
                } else {
                    RemoteTool(workspace: workspace, id: id, catalog: catalog, tool: choice)
                }
            }
    }
}

private struct TerminalSheet: View {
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

private struct RemoteTool: View {
    let workspace: CodeWorkspaceClient
    let id: String
    let catalog: CodeCapabilities
    let tool: Tool
    @Environment(\.dismiss) private var dismiss
    @State private var snapshot: CodeSession?
    @StateObject private var browser = CodeFileBrowser()
    @State private var file: CodeFile?
    @State private var text = ""
    @State private var command = ""
    @State private var result: CodeCommandResult?
    @State private var busy = false
    @State private var problem: String?
    @State private var confirmRun = false
    @State private var discard = false
    @State private var needsRefresh = false

    private var dirty: Bool { file != nil && file?.content != text }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                if let snapshot, file == nil {
                    Label("\(snapshot.repository) / \(snapshot.branch) · \(snapshot.host)",
                          systemImage: "arrow.triangle.branch").foregroundStyle(.secondary).font(.callout)
                }
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                }
                if let snapshot, catalog.allowsEditing(snapshot) {
                    if tool == .files { editor }
                    else if catalog.allowsCommand(snapshot) { console(snapshot) }
                }
                if busy { ProgressView("Waiting for GAIA…") }
                Spacer(minLength: 0)
            }
            .padding()
            .navigationTitle(file == nil ? tool.rawValue : "Edit file")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if file != nil && !needsRefresh {
                        Button("Files", systemImage: "chevron.left") {
                            if dirty { discard = true } else { backToFiles() }
                        }
                        .accessibilityLabel("Back to files")
                        .disabled(busy)
                    } else {
                        Button("Close") { if dirty { discard = true } else { dismiss() } }.disabled(busy)
                    }
                }
                if let file, let snapshot {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { Task { await save(file, in: snapshot) } }
                            .disabled(!dirty || busy || needsRefresh).keyboardShortcut("s")
                    }
                }
            }
            .interactiveDismissDisabled(dirty || busy)
            .confirmationDialog("Discard unsaved changes?", isPresented: $discard, titleVisibility: .visible) {
                Button("Discard changes", role: .destructive) {
                    if needsRefresh { dismiss() } else { backToFiles() }
                }
            }
            #if os(macOS)
            .frame(minWidth: 680, minHeight: 500)
            #endif
        }
        .task { await load() }
        .task(id: workspace.expiresAt) {
            guard let expiry = workspace.expiration else { return }
            while expiry > Date(), !Task.isCancelled {
                try? await Task.sleep(for: .seconds(min(3600, max(0, expiry.timeIntervalSinceNow))))
            }
            if !Task.isCancelled {
                problem = "Pairing expired. Copy unsaved edits before closing, then pair again."
                needsRefresh = true
            }
        }
    }

    private func backToFiles() {
        file = nil
        text = ""
        problem = nil
    }

    @ViewBuilder private var editor: some View {
        if let file {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: "doc.text").foregroundStyle(.secondary)
                Text(verbatim: file.path).font(.system(.callout, design: .monospaced))
                    .lineLimit(2).truncationMode(.middle)
                if dirty { Text("Edited").font(.caption.weight(.medium)).foregroundStyle(.secondary) }
            }
            SourceEditor(text: $text).disabled(busy).accessibilityLabel("Edit \(file.path)")
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary).allowsHitTesting(false))
        } else if !needsRefresh {
            CodeFileList(browser: browser, workspace: workspace, session: id) { path in
                Task { await open(path) }
            }.disabled(busy)
        }
    }

    @ViewBuilder private func console(_ snapshot: CodeSession) -> some View {
        Text("One isolated command · 30 seconds · No network").font(.caption).foregroundStyle(.secondary)
        TextField("Command", text: $command, axis: .vertical)
            .font(.system(.body, design: .monospaced)).lineLimit(2...6)
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            .disabled(busy || needsRefresh)
        Button("Run command", systemImage: "play.fill") { confirmRun = true }
            .buttonStyle(.borderedProminent)
            .disabled(command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy || needsRefresh)
            .confirmationDialog("Run this command on \(snapshot.host)?", isPresented: $confirmRun, titleVisibility: .visible) {
                Button("Run once") { Task { await run(in: snapshot) } }
            } message: { Text(verbatim: command) }
        if let result {
            Text("Exit code \(result.exitCode)").font(.headline)
            ScrollView {
                Text(verbatim: result.output).font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func load() async {
        busy = true
        defer { busy = false }
        do {
            let session = try await workspace.sessions.detail(id: id)
            if tool == .command && !catalog.allowsCommand(session) {
                problem = "This host only supports approved checks."
                return
            }
            guard catalog.allowsEditing(session) else {
                problem = "Open this tool once the session is ready for review."
                return
            }
            snapshot = session
        } catch { problem = "Couldn’t open this workspace. Check your access and try again." }
    }

    private func open(_ path: String) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let value = try await workspace.file(id: id, path: path)
            file = value
            text = value.content
            problem = nil
        } catch { problem = "Couldn’t open this file." }
    }

    private func save(_ file: CodeFile, in snapshot: CodeSession) async {
        guard !busy && dirty && !needsRefresh else { return }
        busy = true
        defer { busy = false }
        // The editor stays open during suspension. Never rebase a draft onto
        // a newer task or file just because another client saved meanwhile.
        let current: CodeCapabilities
        do {
            current = try await workspace.sessions.capabilities()
            let latest = try await workspace.sessions.detail(id: id)
            guard current.allowsEditing(latest), latest.version == snapshot.version,
                  latest.review?.revision == snapshot.review?.revision,
                  try await workspace.file(id: id, path: file.path).revision == file.revision else {
                problem = "The session or file changed. Nothing was saved. Copy your edits and reopen the latest version."
                needsRefresh = true
                return
            }
        } catch NetworkError.missingBearerToken, NetworkError.httpError(401, _), NetworkError.apiError(401, _, _) {
            problem = "Pairing expired or revoked. Nothing was saved. Copy your edits before pairing again."
            needsRefresh = true
            return
        } catch {
            problem = "Couldn’t verify the latest file. Nothing was saved. Check your connection and try again."
            return
        }
        guard !Task.isCancelled && !needsRefresh else { return }
        do {
            _ = try await workspace.save(file, content: text, in: snapshot, capabilities: current, requestId: UUID())
            dismiss()
        } catch NetworkError.httpError(409, _), NetworkError.apiError(409, _, _) {
            problem = "Another change arrived while saving. Copy your edits and reopen the latest version."
            needsRefresh = true
        } catch {
            problem = "Save unconfirmed. Copy any unsaved text, then close and compare with the latest version."
            needsRefresh = true
        }
    }

    private func run(in snapshot: CodeSession) async {
        guard !busy && !needsRefresh else { return }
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
