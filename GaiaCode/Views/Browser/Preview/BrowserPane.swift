import GaiaSDK
import SwiftUI

/// One tab per authorized task. Layout changes must not create a second browser.
@MainActor @Observable
final class BrowserTab: Identifiable {
    let id = UUID()
    let model = BrowserPreviewModel()
    let entry: String
    let saved: CodeSession
    var pending = true
    var desktop = false
    var enteringText = false
    var showsLandscapeTabs = false
    var text = ""
    var zoom: CGFloat = 1
    var offset = CGSize.zero

    init(entry: String, saved: CodeSession) {
        self.entry = entry
        self.saved = saved
    }

    static func supports(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        return ["html", "htm", "js", "jsx", "ts", "tsx", "mjs", "mts"].contains(ext)
            && CodeDebugger.validPath(path)
    }

    func resetZoom() {
        zoom = 1
        offset = .zero
    }
}

struct BrowserPane: View {
    @Bindable var tab: BrowserTab
    let files: SessionFiles
    let workspace: CodeWorkspaceClient
    let session: CodeSession
    let catalog: CodeCapabilities
    let uncovered: Bool
    let debugger: () -> Void

    @Environment(\.scenePhase) private var phase
    @Environment(\.verticalSizeClass) private var vertical
    @Environment(\.dynamicTypeSize) private var type
    @FocusState private var focused: Bool
    @State private var size = CGSize.zero
    @State private var showingPage = false
    @State private var confirmingStop = false
    @State private var invalidText = false

    private var model: BrowserPreviewModel { tab.model }
    private var visible: Bool { phase == .active && uncovered && !showingPage && files.viewingBrowser }
    private var enhanced: Bool { model.lease?.supportsBrowserInput == true }
    private var path: String { model.snapshot?.path ?? tab.entry }
    private var compact: Bool { size.width < 470 || type.isAccessibilitySize }
    private var viewport: CodeBrowserViewport {
        if tab.desktop { return .legacy }
        return CodeBrowserViewport(width: Int(size.width), height: Int(size.height))
    }
    private var validEntry: Bool {
        guard let file = files.document(FilePath(tab.entry)) else { return false }
        return session.version == tab.saved.version && session.review?.revision == tab.saved.review?.revision
            && !file.hasEdits && !file.model.needsRefresh && !file.invalidated
            && !file.model.accessLost && !file.busy && catalog.allowsShell(session)
    }

    private var browserContent: some View {
        VStack(spacing: 0) {
            if !(focused && vertical == .compact) {
                controls
                Divider()
            }
            if let problem = model.problem {
                message(problem, error: true)
            } else if model.canResume {
                HStack {
                    Label("Paused", systemImage: "pause.circle").font(.callout)
                    Spacer()
                    Button("Debugger", action: debugger)
                    Button("Resume") { model.resume() }
                }.padding(8)
            } else if let notice = model.notice {
                message(notice, error: false)
            }
            canvas
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { newSize in
                    size = newSize
                    sync()
                }
            // Reserve the input row for the initial measurement. Most hosts
            // support typing, so the first capture can use its final height.
            if enhanced && model.snapshot?.state == .running {
                Divider()
                input
            } else if tab.pending || model.starting {
                Divider()
                input.hidden().accessibilityHidden(true)
            }
        }
        .privacySensitive()
    }

    private var monitoredBrowser: some View {
        browserContent
            .onAppear { sync() }
            .onChange(of: visible) { sync() }
            .onChange(of: tab.desktop) { tab.resetZoom(); sync() }
            .onChange(of: focused) { tab.enteringText = focused }
            .onDisappear {
                tab.enteringText = false
                model.setVisible(false)
            }
            .onChange(of: model.didStop, initial: true) {
                if model.didStop && files.preview === tab { files.closeBrowser() }
            }
    }

    var body: some View {
        monitoredBrowser
            // Only the confirmation actions may replace or keep the current debugger.
            .alert("Replace the running debugger?", isPresented: .constant(model.needsConfirmation)) {
                Button("Stop debugger and run app", role: .destructive) { model.confirmReplacement() }
                Button("Cancel", role: .cancel) { model.cancelReplacement(); files.closeBrowser() }
            } message: {
                Text("The active debugger will stop. Unsaved work in the debugger may be lost.")
            }
            .sheet(isPresented: $showingPage) {
                NavigationStack {
                    ScrollView {
                        Text(verbatim: model.snapshot?.page ?? "No page text available.")
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding()
                    }
                    .navigationTitle("Page text")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { showingPage = false } }
                    }
                    #if os(macOS)
                    .frame(minWidth: 380, minHeight: 300)
                    #endif
                }
            }
    }

    private func sync() {
        model.setVisible(visible)
        guard visible, size.width >= 1, size.height >= 1 else { return }
        if tab.pending {
            tab.pending = false
            guard validEntry else { return }
            model.run(path: tab.entry, workspace: workspace, session: tab.saved, catalog: catalog, viewport: viewport)
        } else {
            model.resize(viewport)
        }
    }

    private func source() {
        focused = false
        let source = BrowserTab.supports(path) ? path : tab.entry
        files.showSource(true, for: source)
        files.open(source, explicit: true)
    }

    @ViewBuilder private var canvas: some View {
        if let snapshot = model.snapshot, snapshot.runtime == .browser,
           let css = snapshot.viewport, snapshot.state.active, snapshot.screenshot != nil {
            BrowserCanvas(tab: tab, snapshot: snapshot, viewport: css, visible: visible)
        } else if model.starting || model.busy || tab.pending || model.needsConfirmation {
            ProgressView(model.stopping ? "Stopping…" : "Opening browser…")
        } else {
            ScrollView {
                ContentUnavailableView {
                    Label(model.problem == nil ? "No capture yet" : "Browser unavailable", systemImage: "globe")
                } description: {
                    Text(verbatim: model.snapshot?.reason ?? path)
                } actions: {
                    if model.requiresRun && validEntry {
                        Button("Run app") { tab.pending = true; sync() }.buttonStyle(.borderedProminent)
                    } else if model.canRefresh {
                        Button("Capture page") { model.refresh() }
                    }
                    Button("View source", action: source)
                }
            }
        }
    }

    private func message(_ text: String, error: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Text(text).fixedSize()
                Spacer()
                if error { recovery }
            }
            VStack(alignment: .leading) {
                Text(text).fixedSize(horizontal: false, vertical: true)
                if error { recovery }
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(error ? Color.orange.opacity(0.12) : Color.secondary.opacity(0.09))
    }

    @ViewBuilder private var recovery: some View {
        if model.canRetry { Button("Reconnect") { model.retry() } }
        if model.snapshot?.state.active == true { Button("Debugger", action: debugger) }
    }

    private var controls: some View {
        HStack(spacing: 4) {
            #if os(iOS)
            if vertical == .compact {
                control(tab.showsLandscapeTabs ? "Expand browser" : "Show workspace",
                        tab.showsLandscapeTabs ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left") {
                    tab.showsLandscapeTabs.toggle()
                }
                .accessibilityIdentifier("browser.workspace")
            }
            #endif
            if enhanced && !compact {
                control("Back", "chevron.left") { model.input(.back) }.disabled(!model.canInput)
                control("Forward", "chevron.right") { model.input(.forward) }.disabled(!model.canInput)
            }
            control("Capture page", "camera.viewfinder") { model.refresh() }
                .disabled(!model.canRefresh).accessibilityIdentifier("browser.capture")
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: (path as NSString).lastPathComponent)
                    .lineLimit(1).truncationMode(.middle).font(.callout.weight(.medium))
                    .help(path)
                if let css = model.snapshot?.viewport {
                    Text(verbatim: "\(css.width) × \(css.height)" + (model.live ? " · Live" : ""))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            .frame(maxWidth: .infinity, alignment: .leading)
            if !compact && enhanced {
                control("Reload page", "arrow.clockwise") { model.input(.reload) }.disabled(!model.canInput)
            }
            options
            if model.canStop || model.stopping {
                control("Stop browser", "stop.circle") { confirmingStop = true }
                    .foregroundStyle(.red)
                    .disabled(model.stopping)
                    .accessibilityIdentifier("browser.stop")
                    .confirmationDialog("Stop the running app?", isPresented: $confirmingStop, titleVisibility: .visible) {
                        Button("Stop browser", role: .destructive) { model.stop() }
                        Button("Cancel", role: .cancel) { confirmingStop = false }
                    } message: {
                        Text("Unsaved page state will be lost. Your files and protected drafts stay unchanged.")
                    }
            } else if !model.busy && !model.starting {
                control("Close browser", "xmark") { files.closeBrowser() }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .buttonStyle(.borderless)
    }

    private var options: some View {
        Menu {
            Button("View source", systemImage: "doc.text", action: source)
            Button("Page text", systemImage: "text.alignleft") { showingPage = true }
                .disabled(model.snapshot?.page?.isEmpty != false)
            Toggle("Live", isOn: Binding(get: { model.live }, set: { model.live = $0 }))
            if enhanced && compact {
                Section("Navigation") {
                    Button("Back", systemImage: "chevron.left") { model.input(.back) }
                    Button("Forward", systemImage: "chevron.right") { model.input(.forward) }
                    Button("Reload page", systemImage: "arrow.clockwise") { model.input(.reload) }
                }.disabled(!model.canInput)
            }
            if enhanced && model.lease?.supportsBrowserViewport == true && model.snapshot?.viewportWidth != nil {
                Picker("Viewport", selection: $tab.desktop) {
                    Text("Fit pane").tag(false)
                    Text("Desktop · 1280 × 720").tag(true)
                }
            }
            Section("Zoom") {
                Button("Zoom in", systemImage: "plus.magnifyingglass") { tab.zoom = min(4, tab.zoom * 1.5) }
                    .disabled(tab.zoom >= 4)
                Button("Reset zoom", systemImage: "arrow.up.left.and.down.right.magnifyingglass") { tab.resetZoom() }
                    .disabled(tab.zoom == 1)
            }
            Button("Open debugger", systemImage: "ladybug", action: debugger)
            Button("Detach", systemImage: "rectangle.portrait.and.arrow.right") { files.closeBrowser() }
                .disabled(model.busy || model.stopping)
        } label: {
            Image(systemName: "ellipsis.circle").frame(width: hitSize, height: hitSize)
        }
        .menuIndicator(.hidden)
        .accessibilityLabel("Browser options")
        .accessibilityIdentifier("browser.options")
        .help("Browser options")
    }

    private var hitSize: CGFloat {
        #if os(macOS)
        28
        #else
        44
        #endif
    }

    private func control(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.body.weight(.medium))
                .frame(width: hitSize, height: hitSize)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(title).help(title)
    }

    private func sendText() {
        guard !tab.text.isEmpty else { return }
        guard model.canInput else { return }
        invalidText = !model.input(.text(tab.text))
        if !invalidText { tab.text = "" }
    }

    private var input: some View {
        VStack(alignment: .leading, spacing: 2) {
            if invalidText {
                Text("Remove line breaks or control characters. Use the key menu for Enter or Tab.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 4) {
                Menu {
                    ForEach(["Enter", "Tab", "Shift+Tab", "Escape", "Space", "Backspace", "Delete",
                             "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", "Home", "End", "PageUp", "PageDown"],
                            id: \.self) { key in
                        Button(key) { model.input(.key(key)) }
                    }
                } label: {
                    Image(systemName: "keyboard").frame(width: hitSize, height: hitSize)
                }
                .accessibilityLabel("Send key").menuIndicator(.hidden)
                .disabled(!model.canInput).help("Send key")
                TextField("Insert test text", text: $tab.text)
                    .focused($focused)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { sendText() }
                    .onChange(of: tab.text) { invalidText = false }
                    .accessibilityIdentifier("browser.text")
                    .accessibilityHint("Select a field on the page first. Use test data only.")
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.send)
                    #endif
                control("Insert text", "arrow.up.circle.fill", sendText)
                    .disabled(!model.canInput || tab.text.isEmpty)
                    .accessibilityIdentifier("browser.insert")
                control("Send Enter", "return") { model.input(.key("Enter")) }
                    .disabled(!model.canInput).accessibilityIdentifier("browser.enter")
                #if os(iOS)
                if focused {
                    control("Dismiss keyboard", "keyboard.chevron.compact.down") { focused = false }
                }
                #endif
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
    }
}
