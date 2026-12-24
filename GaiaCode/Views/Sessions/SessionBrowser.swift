import GaiaCodeReview
import GaiaSDK
import SwiftUI

struct SessionBrowser: View {
    let workspace: CodeWorkspaceClient
    let renew: () -> Void
    let disconnected: (Bool) -> Void

    @Environment(\.scenePhase) private var phase
    @State private var linked = false
    @State private var signingOut = false
    @State private var confirmLogout = false
    @State private var toolPresented = false
    @Environment(\.horizontalSizeClass) private var width
    @State private var visibility: NavigationSplitViewVisibility = .all
    #if os(macOS)
        @Environment(\.self) private var styles
    #endif

    @State private var model = SessionBrowserViewModel()

    private var sidebar: some View {
        List {
            if model.renewalRequired {
                Label("Pairing expired or revoked. Pair again to open your sessions.", systemImage: "lock")
                Button("Pair again", systemImage: "link", action: renew)
            } else if model.failed {
                Text(
                    model.catalog == nil
                        ? "Sessions unavailable. Check the server or pair again."
                        : "Couldn’t refresh. Showing the previous list.")
                Button("Retry") { Task { await load() } }
            } else if model.catalog == nil {
                ProgressView("Loading…")
            }

            if let catalog = model.catalog, catalog.canCreate && !catalog.targets.isEmpty {
                Button("New session", systemImage: "square.and.pencil") { model.creating = true }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
            }
            if let catalog = model.catalog {
                if catalog.projects == true && catalog.canReview {
                    Button("Linked tasks", systemImage: "rectangle.split.2x1") { linked = true }
                }
                CodeRoutinesButton(api: workspace.sessions, catalog: catalog) { result in
                    model.show(result, first: true)
                }
                OpenSharedSession(api: workspace.sessions) { item in
                    model.show(item)
                }
                if model.items.isEmpty && model.filter.isEmpty {
                    ContentUnavailableView(
                        "No sessions yet", systemImage: "tray",
                        description:
                            Text(
                                catalog.canCreate && !catalog.targets.isEmpty
                                    ? "Start a session to review your agent’s work."
                                    : "Open a shared session or check repository access."))
                }
                SessionOrganizer(
                    api: workspace.sessions, items: model.visible, projects: catalog.projects == true,
                    archive: catalog.archive == true,
                    refreshID: model.refreshID, selectedID: model.selected
                ) { item in
                    model.selected = item.id
                }
                if model.visible.isEmpty && !model.filter.isEmpty { ContentUnavailableView.search(text: model.filter) }
                OlderSessions(api: workspace.sessions, items: $model.items, cursor: $model.nextPage).id(
                    model.generation)
            }
        }
        .privacySensitive()
        .searchable(text: $model.filter, prompt: "Search sessions")
        .navigationSplitViewColumnWidth(min: 256, ideal: 282, max: 360)
        .navigationTitle("GAIA Code")
        .refreshable { await load() }
        .toolbar {
            Menu("Session options", systemImage: "ellipsis") {
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await load() } }
                    .keyboardShortcut("r")
                Divider()
                Button("Disconnect", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                    confirmLogout = true
                }
                .disabled(model.renewalRequired)
            }
            .confirmationDialog(
                "Disconnect and revoke this window’s access?", isPresented: $confirmLogout,
                titleVisibility: .visible
            ) {
                Button("Disconnect", role: .destructive) { Task { await disconnect() } }
            }
        }
    }

    private var detail: some View {
        Group {
            if let selected = model.selected, let catalog = model.catalog {
                SessionDetail(
                    workspace: workspace, id: selected, catalog: catalog, visibility: $visibility,
                    toolPresented: $toolPresented, refreshID: model.refreshID, refresh: load
                ) { version in
                    model.update(version)
                }.id(selected).privacySensitive()
            } else {
                if model.catalog == nil && !model.failed && !model.renewalRequired {
                    ProgressView("Loading sessions…")
                } else if model.renewalRequired {
                    ContentUnavailableView(
                        "Access expired", systemImage: "lock",
                        description: Text("Pair again from the sidebar."))
                } else {
                    ContentUnavailableView(
                        "Select a session", systemImage: "chevron.left.forwardslash.chevron.right",
                        description: Text("Open a task to inspect changes and run checks."))
                }
            }
        }
    }

    var body: some View {
        Group {
            if width == .compact {
                NavigationStack {
                    sidebar.navigationDestination(item: $model.selected) { _ in detail }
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
        .overlay {
            if signingOut {
                ProgressView("Disconnecting…").padding().background(
                    .regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            if !toolPresented { await load() }
            guard !Task.isCancelled, let expiration = workspace.expiration else { return }
            while expiration > Date(), !Task.isCancelled {
                try? await Task.sleep(for: .seconds(min(3600, max(0, expiration.timeIntervalSinceNow))))
            }
            if !Task.isCancelled && !toolPresented { model.expire() }
        }
        .onChange(of: model.catalog == nil) { if model.catalog == nil { linked = false } }
        .sheet(isPresented: $linked, onDismiss: { Task { await load() } }) {
            if let catalog = model.catalog {
                LinkedTasksView(api: workspace.sessions, catalog: catalog, rows: model.items, current: model.selected) {
                    item in
                    model.show(item)
                }
            }
        }
        .sheet(isPresented: $model.creating) {
            if let catalog = model.catalog {
                CodePrompt(
                    api: workspace.sessions, targets: catalog.targets, item: nil, model: catalog.model,
                    models: catalog.selectableModels, catalog: catalog
                ) { result in
                    model.creating = false
                    if let result { model.show(result, first: true) }
                    Task { await load() }
                }
            }
        }
    }

    private func load() async { await model.load(workspace) }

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
