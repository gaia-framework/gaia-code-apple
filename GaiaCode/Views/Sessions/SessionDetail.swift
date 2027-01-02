import GaiaCodeReview
import GaiaSDK
import SwiftUI

struct SessionDetail: View {
    let workspace: CodeWorkspaceClient
    let id: String
    let catalog: CodeCapabilities
    let panes: SessionPanes
    @Binding var toolPresented: Bool
    @Binding var preferredWidth: Double
    let refreshID: UUID
    let refresh: () async -> Void
    var organization = CodeOrganizationViewModel()
    @State private var requestedRetry: CodeSession?
    var questionDrafts = QuestionDraftStore()
    var openRelated: ((CodeSession) -> Void)?
    let changed: (CodeSession) -> Void
    @State private var regularTool: Tool?
    @State private var inCallTool: Tool?
    private var tool: Tool? { regularTool ?? inCallTool }
    @State private var voiceRefreshID: UUID?
    @State private var choosingRepository = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.codeSpeech) private var speech
    private var voiceCall: VoiceCallModel? {
        guard let call = speech?.call, call.sessionID == id else { return nil }
        return call
    }

    private var decisionCallBar: CodeDecisionCallBar? {
        guard let voiceCall, voiceCall.busy else { return nil }
        return CodeDecisionCallBar(observing: voiceCall) { VoiceDecisionBar(call: voiceCall) }
    }

    @State private var canShowAlongside = false
    @State private var openedFile = false
    @State private var currentBrowser: CodeBrowserActivity?

    private var canBrowse: Bool {
        if let session { return catalog.allowsEditing(session) }
        return false
    }

    private var allowedTabs: [InspectorTab] {
        guard let session else { return [.changes] }
        return InspectorTab.available(catalog, in: session)
    }

    private var fileTabs: some View {
        HStack(spacing: 8) {
            if let session, let openRelated, session.parentTaskId != nil || session.relatedTasks?.isEmpty == false {
                Button {
                    choosingRepository = true
                } label: {
                    if width == .compact || typeSize.isAccessibilitySize {
                        Image(systemName: "arrow.triangle.branch").frame(minWidth: 44, minHeight: 44)
                    } else {
                        Label(session.repository, systemImage: "arrow.triangle.branch")
                            .font(.callout).lineLimit(1).truncationMode(.middle).frame(maxWidth: 156)
                    }
                }
                .accessibilityLabel("Switch repository")
                .accessibilityValue(session.repository)
                .accessibilityIdentifier("code.related.switch")
                .help("Switch repository · \(session.repository)")
                .sheet(isPresented: $choosingRepository) {
                    RepositoryList(
                        current: session, api: workspace.sessions,
                        canNavigate: !panes.coding.busy && voiceCall?.busy != true,
                        open: openRelated, changes: { openTab(.changes) }, presented: $choosingRepository
                    )
                }
            }
            FileTabStrip(files: panes.files, available: allowedTabs, activate: activateTab, close: closeTab)
        }
    }

    private func activateTab(_ choice: InspectorTab) {
        guard allowedTabs.contains(choice) else { return }
        taskFocused = false
        questionFocused = false
        if choice == .side && panes.tab == .side { panes.select(.history) }
        panes.files.select(choice)
    }

    private func closeTab(_ choice: InspectorTab) {
        let last = (canBrowse ? panes.files.openTabs.count : panes.files.tools.count) == 1
        panes.files.closeTool(choice)
        if last {
            panes.inspecting = false
            panes.select(.history)
        }
    }

    private func openTab(_ choice: InspectorTab) {
        activateTab(choice)
        if canShowAlongside {
            panes.showInspector(canDiscuss: catalog.sideChat == true)
        } else {
            panes.select(.changes)
        }
    }

    private var visibleTool: InspectorTab? {
        guard session != nil else { return .changes }
        if canBrowse && (panes.files.viewingBrowser || panes.files.active != nil) { return nil }
        return allowedTabs.contains(panes.files.selectedTool) ? panes.files.selectedTool : .changes
    }

    @ViewBuilder private func embeddedTools(showsReview: Bool, size: CGFloat) -> some View {
        if let session {
            if showsReview && visibleTool == .sharedBrowser && catalog.allowsBrowser(session) {
                SharedBrowserPane(workspace: workspace, session: session, catalog: catalog, uncovered: tool == nil) {
                    currentBrowser = $0
                }
                    .id(session.id)
                    .frame(width: size)
            }
            if showsReview && visibleTool == .files && canBrowse {
                CodeFileList(browser: panes.files.browser, workspace: workspace, session: id, open: showFile)
                    .padding(12)
                    .frame(width: size)
                    .onAppear { panes.files.prepareBrowser(version: session.version) }
                    .onChange(of: session.version) { panes.files.prepareBrowser(version: session.version) }
            }
            if panes.files.tools.contains(.terminal) && allowedTabs.contains(.terminal) {
                let visible = showsReview && visibleTool == .terminal
                Group {
                    if catalog.allowsShell(session) {
                        TerminalSheet(workspace: workspace, id: id, catalog: catalog, presented: visible && tool == nil,
                                      detach: { closeTab(.terminal) })
                    } else {
                        RemoteTool(workspace: workspace, id: id, catalog: catalog, tool: .command,
                                   files: panes.files, inline: true, presented: visible && tool == nil,
                                   openFile: { _, _ in
                                       // The command pane has no file picker. Files open through the Files pane.
                                   })
                    }
                }
                .frame(width: size)
                .paneVisible(visible)
            }
            if showsReview && visibleTool == .side && panes.tab != .side {
                SideDiscussion(api: workspace.sessions, id: id, model: panes.discussion, active: true,
                               focused: $questionFocused, focusMode: focusMode,
                               openFile: canBrowse ? showFile : nil, code: codingAvailable ? showCoding : nil)
                    .frame(width: size)
            }
        }
    }

    /// A full-screen cover hides the session owner and tears down audio.
    /// Choose the presentation once so hanging up never closes an editor.
    private func present(_ choice: Tool) {
        if voiceCall?.busy == true {
            inCallTool = choice
        } else {
            regularTool = choice
        }
    }
    @State private var session: CodeSession?
    @FocusState private var questionFocused: Bool
    @FocusState private var taskFocused: Bool
    @State private var typingToCall = false
    @State private var insertionTooLong = false
    #if os(iOS)
    @Environment(\.verticalSizeClass) private var height
    #endif

    private func showFile(_ path: String) {
        guard canBrowse else { return }
        questionFocused = false
        taskFocused = false
        panes.files.open(path, explicit: true)
        if canShowAlongside {
            panes.showInspector(canDiscuss: catalog.sideChat == true)
        } else { panes.select(.changes) }
    }

    private var focusMode: Bool {
        #if os(iOS)
        height == .compact && ((questionFocused && (panes.tab == .side || visibleTool == .side))
            || ((taskFocused || typingToCall) && panes.tab == .history)
            || (panes.tab == .changes && canBrowse && (panes.files.editing || browserFocusMode)))
        #else
        false
        #endif
    }
    private var browserFocusMode: Bool {
        guard panes.files.viewingBrowser, let tab = panes.files.preview else { return false }
        return tab.enteringText || !tab.showsLandscapeTabs
    }

    @GestureState private var drag: CGFloat = 0
    @Environment(\.layoutDirection) private var direction
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var typeSize

    private typealias Pane = SessionPanes.Pane

    @ScaledMetric(relativeTo: .body) private var pickerWidth: CGFloat = 420

    private func paneBar(canSplit: Bool, split: Bool) -> some View {
        // During a task the files are retained but the review is what actually opens.
        let browser = canBrowse && panes.files.viewingBrowser && panes.files.preview != nil
        let file = canBrowse && panes.files.active != nil
        let toolName = visibleTool?.rawValue ?? "Changes"
        let paneName: String = if browser { "App preview" } else if file { "Files" } else { toolName }
        let action = file && !browser ? "Show file alongside" : "Show \(paneName.lowercased()) alongside"
        let canOpen = canSplit && !split
        return ZStack(alignment: .trailing) {
            Group {
                if split && catalog.sideChat != true {
                    Label("Activity", systemImage: "clock").font(.headline).accessibilityAddTraits(.isHeader)
                } else {
                    Picker("Session pane", selection: Binding(get: { panes.tab }, set: panes.select)) {
                        Label("Activity", systemImage: "clock").tag(Pane.history)
                        if !split {
                            // Side chat is already named in the tab strip beside the other tools.
                            Label(visibleTool == .side ? "Workspace" : paneName, systemImage: "doc.on.doc")
                                .tag(Pane.changes)
                        }
                        if catalog.sideChat == true {
                            Label("Discuss", systemImage: "text.bubble").tag(Pane.side)
                        }
                    }
                    .modifier(SessionPickerStyle(compact: typeSize.isAccessibilitySize || (width == .compact && typeSize >= .xxLarge)))
                    .labelsHidden()
                    .disabled(session == nil)
                }
            }
            .frame(maxWidth: pickerWidth)
            .padding(.horizontal, canOpen ? 64 : 0)
            .frame(maxWidth: .infinity)
            if canOpen {
                Button(action, systemImage: "sidebar.trailing") {
                    panes.showInspector(canDiscuss: catalog.sideChat == true)
                }
                .labelStyle(.iconOnly)
                .help(action)
                .accessibilityHint("Opens the inspector beside the conversation.")
                .keyboardShortcut("i", modifiers: [.command, .option])
            }
        }
        .padding(.horizontal)
    }

    private var inspectorBar: some View {
        HStack(spacing: 12) {
            fileTabs
            Button("Expand inspector", systemImage: "arrow.up.left.and.arrow.down.right") { panes.select(.changes) }
                .labelStyle(.iconOnly).help("Expand inspector")
            Button("Close inspector", systemImage: "xmark") { panes.inspecting = false }
                .labelStyle(.iconOnly).help("Close inspector")
                .keyboardShortcut("i", modifiers: [.command, .option])
        }
        #if os(iOS)
        .buttonStyle(.bordered)
        .controlSize(.regular)
        #endif
        .padding(.horizontal)
    }

    private func resizeHandle(_ layout: SessionColumns) -> some View {
        let sign: CGFloat = direction == .rightToLeft ? 1 : -1
        return HStack(spacing: 0) { Divider() }
            .overlay {
                Capsule().fill(.secondary).frame(width: 4, height: 32)
                    .frame(width: 44, height: 72)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(coordinateSpace: .global)
                        .updating($drag) { value, delta, _ in delta = sign * value.translation.width }
                        .onEnded { preferredWidth = layout.size(offset: sign * $0.translation.width) })
                    .onTapGesture(count: 2) { preferredWidth = 0 }
                    .accessibilityElement()
                    .accessibilityLabel("Inspector width")
                    .accessibilityValue("\(Int(layout.size(offset: drag))) points")
                    .accessibilityAdjustableAction { adjustment in
                        preferredWidth = layout.size(offset: adjustment == .increment ? 48 : -48)
                    }
                    .accessibilityAction(named: "Reset width") { preferredWidth = 0 }
                    #if os(macOS)
                    .help("Drag to resize, double-click to reset")
                    #else
                    .accessibilityHint("Swipe up or down to adjust the width")
                    #endif
            }
    }

    private func showCoding() {
        questionFocused = false
        if canShowAlongside && panes.tab == .changes { panes.inspecting = true }
        panes.select(.history)
    }

    private func focusComposer() {
        showCoding()
        Task { @MainActor in
            await Task.yield()
            guard panes.tab == .history, codingAvailable else { return }
            taskFocused = true
        }
    }

    private func recovery(_ item: CodeSession) -> CodeFailureRecovery? {
        guard catalog.failureRecovery == true, item.currentFailure != nil, !panes.coding.busy,
              voiceCall?.busy != true, !(canShowAlongside && panes.inspecting) else { return nil }
        // A single-repository result already links straight to the patch below.
        // Keep a direct shortcut when the summary would open a repository list.
        let showsDiffLink = item.review?.files?.isEmpty == false && item.parentTaskId == nil
            && item.relatedTasks?.isEmpty != false
        return CodeFailureRecovery(item, api: workspace.sessions, catalog: catalog, organization: organization,
            changes: showsDiffLink ? nil : { openTab(.changes) },
            followUp: CodingTurnModel.routeAvailable(item, catalog) ? focusComposer : nil,
            retry: workspace.sessions.allowsReview(.rerun, on: item, capabilities: catalog) ? {
                openTab(.changes)
                requestedRetry = item
            } : nil)
    }

    private func showQuestions() {
        taskFocused = false
        panes.select(.side)
    }

    private var codingAvailable: Bool {
        guard let session else { return false }
        return CodingTurnModel.allowed(session, catalog)
    }

    @ViewBuilder private func activity(_ item: CodeSession) -> some View {
        let acceptsHistory = panes.coding.acceptsHistory(item, catalog: catalog)
        VStack(spacing: 0) {
            if inCallTool == nil, let speech, let voiceCall {
                VoiceCallBar(workspace: workspace, speech: speech, call: voiceCall,
                             permissions: item.permissions, editingChanged: { typingToCall = $0 })
            }
            if let activity = currentBrowser, catalog.allowsBrowser(item),
               !(canShowAlongside && panes.inspecting && visibleTool == .sharedBrowser) {
                BrowserActivityRow(activity: activity) { openTab(.sharedBrowser) }
            }
            SessionHistory(item: item, api: workspace.sessions, window: panes.historyWindow,
                           openFile: canBrowse ? showFile : nil,
                           canReview: catalog.canReview,
                           openRelated: openRelated,
                           openChanges: { openTab(.changes) },
                           openChecks: allowedTabs.contains(.checks) ? { openTab(.checks) } : nil,
                           canNavigate: !panes.coding.busy && voiceCall?.busy != true,
                           recovery: recovery(item), showsControls: codingAvailable,
                           insert: acceptsHistory ? { addToDraft($0, from: item) } : nil,
                           compose: acceptsHistory ? { compose($0, from: item) } : nil)
            if codingAvailable {
                CodingControls(api: workspace.sessions, session: item, catalog: catalog,
                               files: panes.files, model: panes.coding, focused: $taskFocused,
                               compact: focusMode, discuss: catalog.sideChat == true && !item.isChat ? showQuestions : nil,
                               reopen: showFile, refresh: refresh,
                               voice: item.isChat || speech?.catalog == nil || voiceCall?.busy == true ? nil : openVoice,
                               typingToCall: typingToCall && (width == .compact || focusMode))
            }
            if !item.isChat && speech?.catalog != nil && voiceCall?.busy != true && !CodingTurnModel.composerAvailable(item, catalog) {
                Button("Voice call and saved conversation", systemImage: "headphones", action: openVoice)
                    .padding(.bottom, 12)
            }
        }
        .frame(maxWidth: 820)
        .alert("Message won’t fit", isPresented: $insertionTooLong) {
            Button("OK", role: .cancel) { insertionTooLong = false }
        } message: {
            Text("Your draft is unchanged. Shorten it or copy part of the message to stay within 4,000 characters.")
        }
    }

    private func compose(_ action: CodeTurnView.DraftAction, from source: CodeSession) {
        guard panes.tab == .history, let session, session.id.utf8.elementsEqual(id.utf8) else { return }
        switch panes.coding.insert(action, from: source, into: session, catalog: catalog) {
        case .inserted:
            questionFocused = false
            taskFocused = true
        case .tooLong:
            insertionTooLong = true
        case .unavailable:
            break
        }
    }

    /// Load a single page of text with the selected task. Starting audio or
    /// requesting a recording still requires an explicit user interaction.
    private func loadCallHistory() async {
        guard let speech, speech.catalog != nil, session?.id == id,
              speech.call?.busy != true, !Task.isCancelled else { return }
        let call = voiceCall ?? VoiceCallModel(sessionID: id, preparing: false)
        speech.call = call
        await call.history(using: workspace)
    }

    private func openVoice() {
        guard let speech, speech.call?.busy != true else { return }
        taskFocused = false
        speech.stop()
        speech.playbackError = nil
        if let voiceCall, voiceCall.preparing {
            voiceCall.preparing = false
            return
        }
        let call = voiceCall ?? VoiceCallModel(sessionID: id)
        call.preparing = true
        call.historyExpanded = false
        speech.call = call
        Task { await call.history(using: workspace) }
    }

    private func addToDraft(_ text: String, from source: CodeSession) {
        guard panes.tab == .history, let session, session.id.utf8.elementsEqual(id.utf8) else { return }
        switch panes.coding.insertTranscript(text, from: source, into: session, catalog: catalog) {
        case .inserted:
            voiceCall?.preparing = false
            voiceCall?.historyExpanded = false
            showCoding()
            taskFocused = true
        case .tooLong:
            insertionTooLong = true
        case .unavailable:
            break
        }
    }

    private func sessionPanes(in proxy: GeometryProxy) -> some View {
        let layout = SessionColumns(width: proxy.size.width, preferred: preferredWidth)
        let canSplit = layout.fits && width != .compact && typeSize < .xxLarge
            && catalog.canReview && session != nil && session?.isChat != true
        let split = canSplit && panes.inspecting && panes.tab != .changes
        let trailing = split ? layout.size(offset: drag) : 0
        let showsReview = split || panes.tab == .changes || session == nil
        let browser = panes.files.viewingBrowser && canBrowse ? panes.files.preview : nil
        let activeFile = canBrowse && browser == nil ? panes.files.active : nil
        let reviewShowing = showsReview && (visibleTool == .changes || visibleTool == .checks)
        let editorFocused = canBrowse && !canSplit && showsReview && panes.files.editing
        let discussing = panes.tab == .side && catalog.sideChat == true && session != nil

        let content = VStack(spacing: 0) {
            if let session, session.accessMode == "full" || session.accessMode == "read" {
                let full = session.accessMode == "full"
                Label(full ? "Full access · \(session.host)" : "Read only · \(session.host)",
                      systemImage: full ? "exclamationmark.shield.fill" : "eye")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(full ? Color.orange : Color.secondary)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .background(full ? Color.orange.opacity(0.12) : Color.secondary.opacity(0.08))
                    .accessibilityIdentifier("code.session.access")
            }
            if inCallTool == nil, panes.tab != .history, let speech, let voiceCall, voiceCall.busy {
                VoiceCallBar(workspace: workspace, speech: speech, call: voiceCall,
                             permissions: session?.permissions, returnToChat: showCoding)
            }
            if !focusMode && !editorFocused && session?.isChat != true {
                HStack(spacing: 0) {
                    paneBar(canSplit: canSplit, split: split)
                        #if os(iOS)
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        #endif
                        .frame(maxWidth: .infinity)
                    if split {
                        Divider()
                        inspectorBar.frame(width: trailing)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 9)
                Divider()
            }
            if !split && showsReview && session != nil && !(focusMode && browserFocusMode) {
                fileTabs.padding(.horizontal, 12).padding(.vertical, 4)
                Divider()
            }
            // Retain one review, including its verification, diff scope and pending actions.
            ZStack(alignment: .trailing) {
                ZStack {
                    if panes.tab == .history, let session { activity(session) }
                    if discussing {
                        SideDiscussion(
                            api: workspace.sessions, id: id, model: panes.discussion, active: discussing,
                            focused: $questionFocused, focusMode: focusMode, openFile: canBrowse ? showFile : nil,
                            code: codingAvailable ? showCoding : nil
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.trailing, trailing)
                CodeReviewView(
                    api: workspace.sessions, id: id, catalog: catalog, workspace: workspace,
                    refreshID: voiceRefreshID ?? refreshID,
                    isInspector: split,
                    reviewPresented: reviewShowing, checksOnly: reviewShowing && visibleTool == .checks,
                    submittedTurn: panes.coding.receipt,
                    requestChanges: focusComposer,
                    // A hidden iOS list can leave a recycled action in the accessibility tree.
                    showsTaskControls: reviewShowing
                        && !(panes.tab == .history && codingAvailable),
                    organization: organization, requestedRetry: $requestedRetry,
                    sessionChanged: { item in
                        session = item
                        if let item { changed(item) }
                    }
                )
                .frame(width: split ? trailing : proxy.size.width)
                .disabled(panes.coding.busy)
                .paneVisible(reviewShowing)
                embeddedTools(showsReview: showsReview, size: split ? trailing : proxy.size.width)
                if showsReview, let browser, let session, catalog.allowsShell(session) {
                    BrowserPane(tab: browser, files: panes.files, workspace: workspace, session: session,
                                catalog: catalog, uncovered: tool == nil, debugger: { openTab(.terminal) })
                        .id(browser.id)
                        .frame(width: split ? trailing : proxy.size.width)
                } else if showsReview, let activeFile, let session {
                    SessionDocument(
                        workspace: workspace, session: session, catalog: catalog, key: activeFile,
                        files: panes.files, refreshID: refreshID
                    )
                    .id(activeFile)
                    .frame(width: split ? trailing : proxy.size.width)
                }
                if split { resizeHandle(layout).padding(.trailing, trailing) }
            }
        }

        let selectedPanes = content
            .onChange(of: allowedTabs) {
                if session != nil { panes.files.reconcileTools(allowedTabs) }
            }
            .onChange(of: panes.files.selection) {
                if visibleTool != .side { questionFocused = false }
            }
            .onChange(of: panes.tab) {
                if panes.tab == .side && visibleTool == .side { panes.files.select(.changes) }
                if panes.tab != .history {
                    taskFocused = false
                    voiceCall?.preparing = false
                }
                if panes.tab != .side { questionFocused = false }
            }
            .onChange(of: canSplit, initial: true) { canShowAlongside = canSplit }

        let sessionActivity = selectedPanes
            .onChange(of: session == nil) { if session == nil { releaseCall() } }
            .onChange(of: session?.browserActivity, initial: true) { currentBrowser = session?.browserActivity }
            .onChange(of: refreshID) { voiceRefreshID = nil }
            .onChange(of: voiceCall?.receiptID) {
                // A spoken follow-up can reactivate an idle session. Fetch that
                // session on task receipts without polling on every audio frame.
                if voiceCall?.receiptID != nil { voiceRefreshID = UUID() }
            }
            .onChange(of: voiceCall?.state) {
                if voiceCall?.state == .ended, speech?.workspace != nil { Task { await refresh() } }
            }

        return sessionActivity
            .onChange(of: session.map(catalog.allowsShell)) { _, allowed in
                if allowed == false { panes.files.closeBrowser() }
            }
            .onChange(of: canBrowse) {
                if !canBrowse, let session, !catalog.allowsDocumentTarget(session) {
                    panes.files.invalidate()
                    panes.files = SessionFiles()
                }
            }
    }

    private var sessionLayout: some View {
        GeometryReader { proxy in
            sessionPanes(in: proxy)
        }
        #if os(macOS)
            .background(Color(nsColor: .windowBackgroundColor))
        #else
            .toolbar(focusMode ? .hidden : .automatic, for: .navigationBar)
        #endif
        .toolbar {
            if let session, catalog.allowsBrowser(session) {
                Button("Browser", systemImage: "globe") { openTab(.sharedBrowser) }
                    .help("Open the task browser")
                    .accessibilityIdentifier("sharedBrowser.open")
            }
            if let session, catalog.allowsEditing(session) {
                Button("Files", systemImage: "folder") {
                    if canShowAlongside { openTab(.files) } else { present(.files) }
                }
                    .keyboardShortcut("o")
                let merge = catalog.mergePreview == true && catalog.allowsManagedReview(session)
                let guest = !catalog.extensions(for: session).isEmpty
                let rebase = catalog.allowsRebase(session)
                if merge || guest || rebase {
                    Menu("Workspace tools", systemImage: "wrench.and.screwdriver") {
                        if rebase {
                            Button("Rebase branch", systemImage: "arrow.triangle.branch") { present(.rebase) }
                        }
                        if merge {
                            Button("Merge file", systemImage: "arrow.triangle.merge") { present(.merge) }
                        }
                        if guest {
                            Button("Extensions", systemImage: "puzzlepiece.extension") { present(.extensions) }
                        }
                    }
                }
                if catalog.allowsShell(session) || catalog.allowsCommand(session) {
                    let shell = catalog.allowsShell(session)
                    let debugOnly = shell && !catalog.allowsCommand(session)
                    let title: String = if debugOnly { "Debugger" } else if shell { "Terminal" } else { "Run command" }
                    Button(title, systemImage: debugOnly ? "ladybug" : "terminal") {
                        if canShowAlongside || panes.files.tools.contains(.terminal) { openTab(.terminal) }
                        else { present(shell ? .shell : .command) }
                    }.keyboardShortcut("`")
                }
            }
        }
    }

    private var sessionContent: some View {
        sessionLayout
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let session {
                    CodeSessionActivity(
                        api: workspace.sessions, session: session, catalog: catalog,
                        historyVisible: panes.tab == .history,
                        questionDrafts: questionDrafts.storage(server: workspace.apiRoot, catalog: catalog, session: session)
                    ) { result in
                        if let result, let current = self.session, result.supersedes(current) {
                            self.session = result
                            changed(result)
                        }
                        Task { await refresh() }
                    }
                    .environment(\.codeDecisionCallBar, decisionCallBar)
                }
            }
            .accessibilityHidden(tool != nil)
            .onChange(of: session?.question.flatMap { $0.items == nil ? nil : $0.id }) { previous, _ in
                if let previous, session != nil {
                    Task {
                        await questionDrafts.completed(server: workspace.apiRoot, authority: catalog.draftScope,
                                                       session: id, group: previous)
                    }
                }
            }
            .task(id: speech?.catalog == nil ? nil : session?.id) {
                await loadCallHistory()
            }
            .onDisappear { releaseCall() }
    }

    private var workspaceContent: some View {
        sessionContent
            .onChange(of: tool?.id) {
                if tool != nil {
                    speech?.stop(for: id)
                    #if os(iOS)
                    panes.files.current?.native.dismissKeyboard()
                    #endif
                    toolPresented = true
                }
            }
            .onChange(of: phase) { _, next in
                if next != .active { panes.files.checkpointAll() }
            }
            .onChange(of: panes.files.writes.receipt?.version) {
                guard let receipt = panes.files.writes.receipt, receipt.id == id else { return }
                if receipt.version >= (session?.version ?? 0) {
                    session = receipt
                    changed(receipt)
                }
                Task { await refresh() }
            }
            .onChange(of: panes.files.writes.invalidated) { _, invalidated in
                if invalidated { Task { await refresh() } }
            }
            #if os(iOS)
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                panes.files.unloadCleanDocuments()
            }
            #endif
    }

    var body: some View {
        workspaceContent
            .workspacePresentation(item: $regularTool, onDismiss: toolClosed, content: workspaceTool)
            .sheet(item: $inCallTool, onDismiss: toolClosed) { choice in
                VStack(spacing: 0) {
                    if let speech, let voiceCall, voiceCall.busy || voiceCall.error != nil {
                        VoiceCallBar(workspace: workspace, speech: speech, call: voiceCall,
                                     permissions: session?.permissions)
                    }
                    workspaceTool(choice)
                }
                #if os(iOS)
                .presentationCompactAdaptation(.sheet)
                #endif
            }
    }

    private func toolClosed() {
        toolPresented = false
        if openedFile, (workspace.expiration ?? .distantFuture) > Date() {
            openedFile = false
        } else {
            Task { await refresh() }
        }
    }

    @ViewBuilder private func workspaceTool(_ choice: Tool) -> some View {
        if choice == .shell {
            TerminalSheet(workspace: workspace, id: id, catalog: catalog)
        } else {
            RemoteTool(workspace: workspace, id: id, catalog: catalog, tool: choice, files: panes.files) { path, snapshot in
                guard let current = session, snapshot.id == id, canBrowse else { return }
                // The browser fetched new session details before listing files.
                // Keep the editor and review on the same revision.
                if snapshot.version >= current.version {
                    session = snapshot
                    changed(snapshot)
                }
                openedFile = snapshot.version == current.version
                    && snapshot.review?.revision == current.review?.revision
                showFile(path)
            }
        }
    }

    private func releaseCall() {
        speech?.stop(for: id)
        guard let voiceCall else { return }
        voiceCall.end()
        speech?.call = nil
    }
}

struct SessionPickerStyle: ViewModifier {
    let compact: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if compact { content.pickerStyle(.menu) } else { content.pickerStyle(.segmented) }
    }
}

private extension View {
    func paneVisible(_ visible: Bool) -> some View {
        opacity(visible ? 1 : 0)
            .disabled(!visible)
            .allowsHitTesting(visible)
            // UIKit can keep a transparent list's recycled cells above the
            // active editor in the accessibility hit-test order.
            .zIndex(visible ? 0 : -1)
            .accessibilityHidden(!visible)
    }

    @ViewBuilder func workspacePresentation<Item: Identifiable, Presented: View>(
        item: Binding<Item?>, onDismiss: @escaping () -> Void,
        @ViewBuilder content: @escaping (Item) -> Presented
    ) -> some View {
        #if os(iOS)
        fullScreenCover(item: item, onDismiss: onDismiss, content: content)
        #else
        sheet(item: item, onDismiss: onDismiss, content: content)
        #endif
    }
}
