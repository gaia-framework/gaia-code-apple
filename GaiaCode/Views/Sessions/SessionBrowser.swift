import GaiaCodeReview
import GaiaSDK
import SwiftUI

struct SessionBrowser: View {
    let workspace: CodeWorkspaceClient
    let renew: () -> Void
    let disconnected: (Bool) -> Void
    #if DEBUG
        @State var createOnLoad = false
    #endif

    @Environment(\.scenePhase) private var phase
    @Environment(\.codeLink) private var link
    @Environment(\.dismissCodeLink) private var dismissLink
    @StateObject private var organization = CodeOrganizationViewModel()
    @State private var handoffFailed = false
    @State private var checkedRestore = false
    @State private var restoredDraft = false
    private let trust = TrustedPairing.shared
    private var disconnectTitle: String { workspace.isTrusted ? "Sign out and forget this device" : "Disconnect" }
    private var reconnectTitle: String { workspace.isTrusted ? "Reconnect" : "Pair again" }
    @State private var linked = false
    @State private var signingOut = false
    @State private var confirmLogout = false
    @State private var confirmUnprotected = false
    @State private var toolPresented = false
    @SceneStorage("session.inspectorWidth") private var preferredWidth = 0.0
    @Environment(\.horizontalSizeClass) private var width
    @State private var visibility: NavigationSplitViewVisibility = .all
    #if os(iOS)
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #elseif os(macOS)
        @Environment(\.self) private var styles
    #endif

    @State private var model = SessionBrowserViewModel()

    @ViewBuilder private var sidebarRows: some View {
        if model.renewalRequired {
            Label("This device’s access ended. Reconnect to continue here. Your task history is saved.", systemImage: "lock")
            Button(reconnectTitle, systemImage: "link", action: renew)
        } else if model.failed || model.sidebarStale {
            Text(
                model.catalog == nil
                    ? "Sessions unavailable. Check the server or pair again."
                    : "Couldn’t refresh. Showing the previous list.")
            Button("Retry") { Task { await load() } }
        } else if model.catalog == nil {
            ProgressView("Loading…")
        }
        if model.renewalUnconfirmed {
            Label("Couldn’t confirm renewed access. Save your edits before pairing expires.", systemImage: "wifi.slash")
                .font(.callout).foregroundStyle(.secondary)
        }

        if let catalog = model.catalog {
            sessionShortcuts(catalog)
                .labelStyle(SessionShortcutLabelStyle())
                #if os(iOS)
                .listRowSeparator(width == .compact ? .visible : .hidden, edges: .bottom)
                #endif
            if model.items.isEmpty && model.filter.isEmpty {
                ContentUnavailableView(
                    "No sessions yet", systemImage: "tray",
                    description:
                        Text(
                            catalog.canStartSession
                                ? "Start a session to review your agent’s work."
                                : "Open a shared session or check repository access."))
            }
            SessionOrganizer(
                api: workspace.sessions, items: model.items, projects: catalog.projects == true,
                archive: catalog.archive == true,
                refreshID: model.refreshID, selectedID: model.selected, mode: .sidebar(search: model.filter),
                catalog: catalog, organization: organization, renamed: { item in
                    model.update(item)
                    if model.selected == item.id { model.refreshID = UUID() }
                }
            ) { item in
                model.selected = item.id
            }
            OlderSessions(api: workspace.sessions, items: $model.items, cursor: $model.nextPage).id(
                model.generation)
        }
    }

    @ViewBuilder
    private func sessionShortcuts(_ catalog: CodeCapabilities) -> some View {
        if catalog.canStartSession {
            Button { model.creating = true } label: {
                Label("New session", systemImage: "square.and.pencil")
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
        }
        if catalog.projects == true && catalog.canReview {
            Button { linked = true } label: {
                Label("Linked tasks", systemImage: "rectangle.split.2x1")
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
        }
        CodeRoutinesButton(api: workspace.sessions, catalog: catalog) { result in
            model.show(result, first: true)
        }
        OpenSharedSession(api: workspace.sessions) { item in
            model.show(item)
        }
    }

    private var sessionOptions: some View {
        Menu("Session options", systemImage: "ellipsis") {
            if !model.renewalRequired, let expiration = workspace.expiration {
                Text("Access until \(expiration.formatted(date: .abbreviated, time: .shortened))")
            }
            Button("Refresh", systemImage: "arrow.clockwise") { Task { await load() } }
                .keyboardShortcut("r")
            Divider()
            if workspace.isTrusted {
                Text("Stay signed in on this device")
                Button("Reconnect after verification", systemImage: "checkmark.shield", action: renew)
            }
            Button(disconnectTitle, systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                confirmLogout = true
            }
            .disabled(model.renewalRequired && !workspace.isTrusted)
        }
        #if os(macOS)
        .menuIndicator(.hidden)
        #endif
        .confirmationDialog(
            workspace.isTrusted ? "Sign out of all windows using this device? Running tasks can continue." : "Disconnect and revoke this window’s access?", isPresented: $confirmLogout,
            titleVisibility: .visible
        ) {
            Button(disconnectTitle, role: .destructive) { Task { await disconnect() } }
        }
    }

    private var sidebar: some View {
        Group {
            #if os(macOS)
            // AppKit's outline list can reenter row measurement when a search
            // inserts sections of different heights. Keep the split view and
            // let SwiftUI lay out the variable-height rows directly.
            // Bound the scroll viewport to the column's safe area. A root
            // ScrollView can otherwise draw rows behind the clear title bar.
            GeometryReader { column in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 9) {
                        sidebarRows
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .frame(width: column.size.width, height: column.size.height)
                .clipped()
            }
            #else
            List {
                sidebarRows
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 18))
            }
            .listSectionSpacing(.compact)
            #endif
        }
        .codeSessionNameDialogs()
        .privacySensitive()
        .searchable(text: $model.filter, prompt: "Search loaded sessions")
        .navigationSplitViewColumnWidth(min: 256, ideal: 282, max: 360)
        .navigationTitle("GAIA Code")
        .refreshable { await load() }
        .toolbar { CodeSettingsToolbar(catalog: model.catalog) }
        #if os(iOS)
        .toolbar { sessionOptions }
        #endif
        #if os(macOS)
        .toolbar {
            if #available(macOS 26, *), visibility != .detailOnly {
                ToolbarItem {
                    Text("GAIA Code")
                        .font(.headline)
                        .lineLimit(1)
                }
                .sharedBackgroundVisibility(.hidden)
            }
        }
        #endif
    }

    #if os(iOS)
    // Keep navigation with the split view even when the detail is empty,
    // the editor is open or the inspector has replaced the Changes tab.
    private var sidebarButton: some View {
        let hidden = visibility == .detailOnly
        return Button {
            withAnimation(reduceMotion ? nil : .default) {
                visibility = hidden ? .all : .detailOnly
            }
        } label: {
            if hidden {
                HStack(spacing: 6) {
                    Image(systemName: "sidebar.leading")
                    Text("Sessions")
                }
            } else {
                Image(systemName: "sidebar.leading")
            }
        }
        .keyboardShortcut("0")
        .accessibilityIdentifier("sessions.sidebar")
        .accessibilityLabel(hidden ? "Show sessions sidebar" : "Hide sessions sidebar")
        .help(hidden ? "Show sessions sidebar" : "Hide sessions sidebar")
    }
    #endif

    private var detail: some View {
        Group {
            if let selected = model.selected, let catalog = model.catalog {
                SessionDetail(
                    workspace: workspace, id: selected, catalog: catalog, panes: model.panes,
                    toolPresented: $toolPresented,
                    preferredWidth: $preferredWidth, refreshID: model.refreshID, refresh: load,
                    organization: organization, questionDrafts: model.questionDrafts,
                    openRelated: { child in
                        guard model.selected == selected, model.catalog != nil else { return }
                        let reviewing = model.panes.tab == .changes
                        model.show(child)
                        if reviewing { model.panes.select(.changes) }
                    }
                ) { version in
                    model.update(version)
                }.id(selected).privacySensitive()
            } else {
                emptyDetail
                    #if os(macOS)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
                    .navigationTitle("Sessions")
                    #endif
            }
        }
    }

    @ViewBuilder private var emptyDetail: some View {
        if model.failed && model.catalog == nil && !model.renewalRequired {
            ContentUnavailableView {
                Label("Sessions unavailable", systemImage: "exclamationmark.triangle")
            } description: {
                Text("Check your connection and try again.")
            } actions: {
                Button("Retry") { Task { await load() } }.buttonStyle(.bordered)
            }
        } else if model.catalog == nil && !model.renewalRequired {
            ProgressView("Loading sessions…")
        } else if model.renewalRequired {
            ContentUnavailableView {
                Label("Reconnect to GAIA", systemImage: "lock")
            } description: {
                Text(workspace.isTrusted ? "Reconnect to check access and refresh your tasks." :
                     "Pairing expired or was revoked. Your task history is saved. Get a new pairing code in GAIA to continue.")
            } actions: {
                Button(reconnectTitle, systemImage: "link", action: renew).buttonStyle(.borderedProminent)
            }
        } else {
            ContentUnavailableView(
                "Select a session", systemImage: "chevron.left.forwardslash.chevron.right",
                description: Text("Open a task to inspect changes and run checks."))
        }
    }

    private var navigation: some View {
        Group {
            if width == .compact {
                NavigationStack {
                    sidebar
                        #if os(iOS)
                        .navigationBarTitleDisplayMode(.inline)
                        .contentMargins(.top, 8, for: .scrollContent)
                        #endif
                        .navigationDestination(item: $model.selected) { _ in detail }
                }
            } else {
                NavigationSplitView(columnVisibility: $visibility) {
                    // Keep the sidebar opaque. The system edge extension can
                    // mirror adjacent diff text beneath a translucent list.
                    sidebar
                        #if os(iOS)
                            .toolbar(removing: .sidebarToggle)
                            .toolbar {
                                if visibility != .detailOnly {
                                    ToolbarItem { sidebarButton }
                                }
                            }
                            .listStyle(.sidebar)
                            .scrollContentBackground(.hidden)
                            .background(Color(uiColor: .secondarySystemGroupedBackground).ignoresSafeArea())
                        #else
                            // Resolve colors from the window before entering the
                            // sidebar's separate vibrancy environment.
                            .buttonStyle(.borderless)
                            .foregroundStyle(Color(Color.primary.resolve(in: styles)))
                            .tint(Color(Color.accentColor.resolve(in: styles)))
                            .environment(\.colorScheme, styles.colorScheme)
                            .scrollContentBackground(.hidden)
                            .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
                            .overlay(alignment: .trailing) {
                                HStack(spacing: 0) { Divider() }
                                    .ignoresSafeArea()
                                    .allowsHitTesting(false)
                            }
                        #endif
                } detail: {
                    Group {
                        if #available(iOS 26, macOS 26, *) {
                            detail.backgroundExtensionEffect(isEnabled: false)
                        } else {
                            detail
                        }
                    }
                    #if os(iOS)
                    .toolbar {
                        if visibility == .detailOnly {
                            ToolbarItem(placement: .topBarLeading) { sidebarButton }
                        }
                    }
                    #else
                    // The compact sidebar only has room for Settings and its
                    // toggle. Keep session actions accessible when it closes.
                    .toolbar {
                        ToolbarItem(placement: .primaryAction) { sessionOptions }
                    }
                    #endif
                }
                .navigationSplitViewStyle(.balanced)
                #if os(macOS)
                .toolbarBackground(.hidden, for: .windowToolbar)
                .focusedSceneValue(\.sessionsSidebar, $visibility)
                #endif
            }
        }
        .disabled(signingOut)
        .overlay {
            if signingOut {
                ProgressView("Disconnecting…").padding().background(
                    .regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
        }
    }

    private var sidebarRefresh: UUID? {
        guard phase == .active, !signingOut, visibility != .detailOnly,
              width != .compact || model.selected == nil else { return nil }
        return model.sidebarRefresh
    }

    private func foregroundInteraction() {
        guard phase == .active, !signingOut else { return }
        if workspace.isTrusted {
            guard trust.workspace?.sharesLease(with: workspace) == true else { return }
            if model.renewalRequired || (workspace.expiration ?? .distantPast) <= Date() {
                renew()
                return
            }
            trust.noteForegroundInteraction()
        }
        model.recordInteraction()
    }

    private var activeNavigation: some View {
        navigation
            .task(id: phase) {
                guard phase == .active else { return }
                // CodeHome records real scene activation. Rebuilding a view is not input.
                model.recordInteraction()
                if !toolPresented { await load() }
                #if DEBUG
                    // The direct preview uses the same sheet and catalog as New session.
                    if createOnLoad, !Task.isCancelled, let catalog = model.catalog,
                       catalog.canStartSession {
                        createOnLoad = false
                        model.creating = true
                    }
                #endif
            }
            .task(id: sidebarRefresh) {
                guard let token = sidebarRefresh else { return }
                await model.watchSidebar(workspace.sessions, generation: token)
            }
            .task(id: phase == .active && !signingOut ? model.accessTimer : nil) {
                guard phase == .active, !signingOut else { return }
                await model.watchAccess(workspace)
            }
    }

    private var interactiveNavigation: some View {
        activeNavigation
            #if os(iOS)
            .gesture(SessionTouchObserver(interact: foregroundInteraction))
            #else
            .simultaneousGesture(TapGesture().onEnded { foregroundInteraction() })
            .simultaneousGesture(DragGesture().onEnded { _ in foregroundInteraction() })
            #endif
            .onKeyPress(phases: .down) { _ in
                if workspace.isTrusted { foregroundInteraction() }
                return .ignored
            }
            .onChange(of: model.rememberedSelection) { _, selection in
                if workspace.isTrusted, checkedRestore, phase == .active, let selection {
                    trust.remember(selection, workspace: workspace)
                }
            }
            .onChange(of: model.filter) { model.recordInteraction() }
            .onChange(of: organization.refreshNeeded) { Task { await load() } }
            .background { SessionInteractionObserver(model: model) }
            .onChange(of: model.activeTask) {
                if !workspace.isTrusted && model.activeTask { model.wakeAccessTimer() }
            }
            .alert("Some edits may be lost", isPresented: $confirmUnprotected) {
                Button("Keep working", role: .cancel) { confirmUnprotected = false }
                Button("Disconnect anyway", role: .destructive) { Task { await disconnect(discarding: true) } }
            } message: {
                Text("A file is still saving or its draft couldn’t be protected. Wait for saving to finish or copy your changes before disconnecting.")
            }
            .onChange(of: model.catalog == nil) { if model.catalog == nil { linked = false } }
    }

    var body: some View {
        interactiveNavigation
            .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
            .task(id: readyLink) { await openLinkedSession() }
            .alert("Restored an unsent draft", isPresented: $restoredDraft) {
                Button("OK") { restoredDraft = false }
            } message: {
                Text("Check the latest task history before sending. Nothing was submitted during reconnection.")
            }
            .alert("Session unavailable", isPresented: $handoffFailed) {
                Button("OK") { handoffFailed = false }
            } message: {
                Text("Check access on the paired server. If you’re editing a file, save your work before opening the link again.")
            }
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
                    NewSessionPrompt(
                        workspace: workspace, catalog: catalog,
                        onInteraction: { model.recordInteraction() }
                    ) { result in
                        model.creating = false
                        if let result {
                            model.show(result, first: true)
                        }
                        Task { await load() }
                    }
                }
            }
            .onCodeRepositoriesChanged { updated in
                guard !signingOut, model.catalog?.draftScope == updated.draftScope else { return }
                model.catalog = updated
                Task { await load() }
            }
            .modifier(CodeSpeechScope(workspace: workspace, catalog: signingOut ? nil : model.catalog))
    }

    private func load() async {
        await model.load(workspace)
        guard workspace.isTrusted, trust.workspace?.sharesLease(with: workspace) == true,
              !checkedRestore, !Task.isCancelled, model.catalog != nil else { return }
        checkedRestore = true
        guard link == nil, model.selected == nil, let selection = trust.saved?.selection else { return }
        let generation = model.generation
        let item: CodeSession
        if let row = model.items.first(where: { $0.id.utf8.elementsEqual(selection.task.utf8) }) {
            item = row
        } else {
            guard let row = try? await workspace.sessions.detail(id: selection.task) else { return }
            item = row
        }
        guard phase == .active, !Task.isCancelled, generation == model.generation,
              link == nil, model.selected == nil, trust.workspace?.sharesLease(with: workspace) == true else { return }
        restoredDraft = model.restore(selection, item: item)
    }

    private var readyLink: SessionLinkRequest? {
        guard phase == .active, !signingOut, !linked, !toolPresented, !model.creating,
              model.catalog != nil || model.failed || model.renewalRequired else { return nil }
        return link
    }

    private func openLinkedSession() async {
        guard let request = readyLink else { return }
        let selection = model.selected
        let authority = model.catalog?.draftScope.map { Data($0.utf8) }
        do {
            guard workspace.sessions.isPaired, model.catalog?.available == true, !model.renewalRequired else {
                throw NetworkError.invalidResponse
            }
            let item = try await workspace.sessions.detail(id: request.session)
            guard !Task.isCancelled, readyLink == request, model.selected == selection else { return }
            guard item.id == request.session, model.catalog?.available == true, !model.renewalRequired,
                  authority == model.catalog?.draftScope.map({ Data($0.utf8) }),
                  !model.panes.files.hasWork, !model.panes.coding.busy else { throw NetworkError.invalidResponse }
            model.show(item)
            model.recordInteraction()
        } catch {
            guard !Task.isCancelled, readyLink == request else { return }
            handoffFailed = true
        }
        dismissLink?()
    }

    private func disconnect(discarding: Bool = false) async {
        guard !signingOut else { return }
        dismissLink?()
        signingOut = true
        if !discarding, !(await model.flushBeforeDisconnect()) {
            signingOut = false
            confirmUnprotected = true
            return
        }
        await model.questionDrafts.disconnect(server: workspace.apiRoot, authority: model.catalog?.draftScope)
        model.clearDocuments()
        if workspace.isTrusted {
            if trust.workspace?.sharesLease(with: workspace) == true { await trust.forget() }
            signingOut = false
            return
        }
        do {
            try await workspace.logout()
            disconnected(true)
        } catch {
            disconnected(false)
        }
    }
}

// Isolate per-keystroke observation from the split view and the session list.
private struct SessionInteractionObserver: View {
    let model: SessionBrowserViewModel

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: model.panes.coding.draft) { model.recordInteraction() }
            .onChange(of: model.panes.discussion.draft) { model.recordInteraction() }
            .onChange(of: model.panes.files.current?.model.text) {
                if model.panes.files.editing { model.recordInteraction() }
            }
    }
}

#if os(iOS)
/// SwiftUI gestures on the split view can consume List row and disclosure
/// taps. Observe the start of a touch without participating in recognition.
private struct SessionTouchObserver: UIGestureRecognizerRepresentable {
    let interact: @MainActor () -> Void

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var interact: (@MainActor () -> Void)?

        func gestureRecognizer(_: UIGestureRecognizer, shouldReceive _: UITouch) -> Bool {
            interact?()
            return false
        }
    }

    func makeCoordinator(converter _: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func updateUIGestureRecognizer(_ recognizer: UITapGestureRecognizer, context: Context) {
        context.coordinator.interact = interact
    }

    func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer {
        let observer = UITapGestureRecognizer()
        context.coordinator.interact = interact
        observer.delegate = context.coordinator
        observer.cancelsTouchesInView = false
        observer.delaysTouchesEnded = false
        return observer
    }
}
#endif

private struct SessionShortcutLabelStyle: LabelStyle {
    #if os(iOS)
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 26
    private let height: CGFloat = 44
    private let spacing: CGFloat = 12
    #else
    private let iconWidth: CGFloat = 16
    private let height: CGFloat = 22
    private let spacing: CGFloat = 8
    #endif

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: spacing) {
            configuration.icon
                .foregroundStyle(.tint)
                .frame(width: iconWidth)
            configuration.title
                .foregroundStyle(Color.primary)
                .multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
        .contentShape(Rectangle())
        #if os(iOS)
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] + iconWidth + spacing }
        #endif
    }
}
