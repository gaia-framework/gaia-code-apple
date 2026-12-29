import GaiaSDK
import SwiftUI

/// The pane is disposable. All live editing state belongs to the authorized window.
struct SessionDocument: View {
    let workspace: CodeWorkspaceClient
    let session: CodeSession
    let catalog: CodeCapabilities
    let key: FilePath
    let files: SessionFiles
    let refreshID: UUID

    private struct Load: Equatable {
        let request: UUID
        let refresh: UUID
        let version: Int
    }

    var body: some View {
        Group {
            if let document = files.document(key), !document.invalidated, !document.model.accessLost {
                DocumentSurface(document: document, files: files, workspace: workspace, session: session, catalog: catalog)
                    .id(document.id)
            } else if files.failed {
                ContentUnavailableView {
                    Label("Couldn’t open file", systemImage: "doc.badge.ellipsis")
                } description: {
                    Text("Check the connection and your file access, or reopen it from the latest list.")
                } actions: {
                    Button("Retry") { files.reload() }
                }
            } else {
                ProgressView("Opening file…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .privacySensitive()
        .task(id: Load(request: files.request, refresh: refreshID, version: session.version)) {
            await files.load(key, workspace: workspace, catalog: catalog, session: session, refreshID: refreshID)
        }
    }
}

private struct DocumentSurface: View {
    @Bindable var document: WorkingDocument
    let files: SessionFiles
    let workspace: CodeWorkspaceClient
    let session: CodeSession
    let catalog: CodeCapabilities
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var height
    @State private var narrowToolbar = false
    @State private var comparing = false
    @State private var copied: CopyTarget?

    private enum CopyTarget: String {
        case contents = "Copied"
        case path = "Path copied"
    }

    private var model: FileEditorViewModel { document.model }
    private var draft: EditorDraftViewModel { document.draft }
    private var path: String { model.file.path }
    private var format: DocumentFormat { DocumentFormat(path) }
    private var isSource: Bool { format == .source || files.showsSource(path) }
    private var input: FileEditorInput {
        let token = document.generation
        return FileEditorInput(model: model, draft: draft, finishing: $document.finishing) {
            !document.invalidated && document.cleanup == nil && document.generation == token
                && files.current === document && document.editing
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            controls
                .onGeometryChange(for: Bool.self) { $0.size.width < 440 } action: { narrowToolbar = $0 }
            Divider()
            if !inlineStatus { status }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .confirmationDialog("Close \(files.title(FilePath(path)))?", isPresented: $document.closing,
                            titleVisibility: .visible) {
            if document.cleanup != nil {
                if !draft.cleanupBlocked {
                    Button("Retry cleanup") { cleanup(closing: true) }
                }
                Button("Close without deleting", role: .destructive) { files.remove(FilePath(path)) }
            } else if !document.hasEdits && draft.warning == nil {
                // Undo can restore the original text just before its checkpoint finishes.
                Button("Close") { cleanup(closing: true) }
            } else {
                if document.canSaveOnClose {
                    Button("Save") { save(closing: true) }
                }
                if model.dirty && document.canKeepOnDevice {
                    Button(draft.needsUnlock ? "Unlock and Keep Draft" : "Keep Draft") { keep() }
                }
                if !model.dirty && (draft.older != nil || draft.warning != nil) {
                    Button("Leave draft on device") { files.remove(FilePath(path)) }
                }
                if model.dirty || draft.older != nil {
                    Button("Discard changes", role: .destructive) { cleanup(closing: true) }
                }
            }
            Button("Cancel", role: .cancel) { document.closing = false }
        } message: {
            if document.cleanup != nil {
                Text("Closing leaves any stored draft untouched.")
            } else if draft.older != nil {
                Text(model.dirty ? "Cancel to compare your edits with the draft on this device."
                     : "Leave the local draft on this device to review it later.")
            } else if model.dirty && !document.canSaveOnClose {
                Text("The task or file changed. Cancel to review your edits before saving.")
            } else if draft.warning != nil {
                Text(model.dirty
                     ? "Your latest edits aren’t protected on this device. Save writes them to the task."
                     : "Closing this tab leaves any stored draft untouched.")
            } else if !document.hasEdits {
                Text("No changes to save.")
            } else {
                Text("Save writes to the task. A protected draft stays on this device.")
            }
        }
        .sheet(isPresented: $comparing) {
            comparison
        }
        .task(id: copied) {
            if copied != nil {
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { copied = nil }
            }
        }
    }

    @ViewBuilder private var content: some View {
        if document.editing && !document.rendered {
            SourceEditor(text: input.text, editable: input.editable, state: document.native)
                .accessibilityLabel("Edit \(path)")
                .padding(.horizontal, 8)
                .padding(.top, 4)
        } else if document.editing && format == .markdown {
            MarkdownFilePreview(source: model.text, editing: input.editable ? input.text : nil)
        } else if model.text.isEmpty {
            ContentUnavailableView("Empty file", systemImage: "doc")
        } else if !document.editing && isSource {
            ScrollView(document.wrap ? .vertical : [.horizontal, .vertical]) {
                Text(verbatim: model.text)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .accessibilityIdentifier("document.source")
            }
        } else {
            if format == .markdown {
                MarkdownFilePreview(source: model.text, path: path) { target in files.open(target, explicit: true) }
            } else if format == .html && HTMLFilePreview.needsRuntime(model.text) {
                ScrollView {
                    ContentUnavailableView {
                        Label("This page needs JavaScript", systemImage: "globe")
                    } description: {
                        if let preview = files.preview {
                            if (preview.model.snapshot?.path ?? preview.entry) == path {
                                Text("View this app in the browser. Reading keeps scripts off.")
                            } else {
                                Text("Stop the current browser before running this page. Reading keeps scripts off.")
                            }
                        } else if !canOfferRun {
                            Text("Reading keeps scripts off. This page needs an interactive task with browser access.")
                        } else if !canLaunch {
                            Text("Save or review your changes before running. Only the saved app can run.")
                        } else {
                            Text("Reading keeps scripts off. Run the saved app in an isolated browser to see this page.")
                        }
                    } actions: {
                        if files.preview != nil {
                            Button("View browser", systemImage: "globe", action: files.presentBrowser)
                        } else if canOfferRun {
                            runButton.buttonStyle(.borderedProminent)
                        }
                        Button("View source") { files.showSource(true, for: path) }
                    }
                }
            } else {
                format.preview(model.text).id(model.file.revision)
            }
        }
    }

    // Plain text already has its filename in the selected tab. Use the space
    // for recovery status and a direct exit from editing, even in landscape.
    private var inlineStatus: Bool {
        format == .source && document.editing && !typeSize.isAccessibilitySize
            && document.cleanup == nil && model.comparison == nil && draft.older == nil
            && model.problem == nil && draft.warning == nil && !document.busy
    }

    private func read() {
        document.deactivate()
        document.editing = false
    }

    private var canOfferRun: Bool {
        catalog.allowsShell(session) && BrowserTab.supports(path)
    }

    private var canLaunch: Bool {
        !document.busy && !document.hasEdits && !model.needsRefresh && document.cleanup == nil
            && !model.accessLost && model.snapshot.version == session.version
            && model.snapshot.review?.revision == session.review?.revision
    }

    private var runButton: some View {
        Button("Run app", systemImage: "play.fill") {
            guard canLaunch else { return }
            if files.preview == nil { files.preview = BrowserTab(entry: path, saved: model.snapshot) }
            files.presentBrowser()
        }
        .disabled(!canLaunch)
        .accessibilityIdentifier("browser.run")
        .help(canLaunch ? "Run the saved app in an isolated browser" : "Save or review your changes before running")
    }

    private var controls: some View {
        HStack(spacing: 8) {
            if format != .source {
                if document.editing {
                    Picker("Editing mode", selection: $document.rendered) {
                        Text("Source").tag(false)
                        Text(format == .markdown ? "Page" : "Preview").tag(true)
                    }
                    .accessibilityIdentifier("editor.mode")
                    .labelsHidden()
                    .modifier(SessionPickerStyle(compact: typeSize.isAccessibilitySize))
                    .frame(maxWidth: 192)
                } else {
                    Picker("File view", selection: Binding(
                        get: { files.showsSource(path) }, set: { files.showSource($0, for: path) }
                    )) {
                        Text("Preview").tag(false)
                        Text("Source").tag(true)
                    }
                    .labelsHidden()
                    .modifier(SessionPickerStyle(compact: typeSize.isAccessibilitySize || (canOfferRun && files.preview == nil && narrowToolbar)))
                    .frame(maxWidth: 210)
                }
            } else {
                if !document.editing {
                    Button(document.wrap ? "Scroll horizontally" : "Wrap lines",
                           systemImage: document.wrap ? "arrow.left.and.right" : "return") {
                        document.wrap.toggle()
                    }.labelStyle(.iconOnly)
                    .help(document.wrap ? "Scroll horizontally" : "Wrap lines")
                }
                if document.editing {
                    Button("Return to reader", systemImage: "doc.text", action: read)
                        .labelStyle(.iconOnly)
                        .help("Return to reader")
                        .disabled(document.busy)
                }
                if inlineStatus {
                    status
                } else {
                    Text(verbatim: files.title(FilePath(path))).font(.callout.monospaced())
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 0)
            if canOfferRun && files.preview == nil && !document.editing
                && (format != .html || isSource || !HTMLFilePreview.needsRuntime(model.text)) {
                ViewThatFits(in: .horizontal) {
                    runButton.fixedSize()
                    runButton.labelStyle(.iconOnly)
                }
            }
            options
            if document.editing {
                Button("Save") { save(closing: false) }
                    .keyboardShortcut("s")
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("editor.save")
                    .disabled(!input.editable || !model.dirty)
            } else {
                Button {
                    let token = document.generation
                    perform {
                        await draft.prepareForEditing(model)
                        guard !document.invalidated, document.generation == token, files.current === document,
                              !model.accessLost, draft.older == nil else { return }
                        document.editing = true
                    }
                } label: {
                    if typeSize.isAccessibilitySize { Label("Edit", systemImage: "pencil").labelStyle(.iconOnly) }
                    else { Label("Edit", systemImage: "pencil") }
                }
                .accessibilityIdentifier("document.edit")
                .help("Edit file")
                .disabled(document.busy || draft.older != nil || document.cleanup != nil)
            }
        }
        #if os(iOS)
        .buttonStyle(.bordered)
        #endif
        .padding(.horizontal, 12).padding(.vertical, height == .compact ? 2 : 7)
    }

    private var options: some View {
        Menu {
            Text(verbatim: path)
            if document.editing {
                Button("Return to reader", systemImage: "doc.text", action: read)
            }
            if canOfferRun && files.preview == nil {
                runButton
                if !canLaunch { Text("Save or review your changes before running.") }
            }
            Button("Copy path", systemImage: "link") { copy(.path) }
                .accessibilityHint("Copy the repository-relative file path")
            Button("Copy contents", systemImage: "doc.on.doc") { copy(.contents) }
            if !document.editing && format != .source && isSource {
                Button(document.wrap ? "Scroll horizontally" : "Wrap lines", systemImage: "return") {
                    document.wrap.toggle()
                }
            }
            if document.hasEdits {
                Button("Check latest version", systemImage: "arrow.clockwise", action: reconcile)
                    .disabled(draft.older != nil || document.cleanup != nil)
            } else {
                Button("Reload file", systemImage: "arrow.clockwise") {
                    document.deactivate()
                    document.editing = false
                    files.reload()
                }
                .disabled(document.cleanup != nil)
            }
            if files.recent.count > 1 {
                Menu("Open tabs", systemImage: "square.stack") {
                    ForEach(files.recent) { tab in
                        Button { files.open(tab.value) } label: {
                            Label(tab.value, systemImage: tab == files.active ? "checkmark" : DocumentFormat(tab.value).icon)
                        }
                    }
                }
            }
            Divider()
            Button("Close tab", systemImage: "xmark") { files.close(path) }
                .keyboardShortcut("w", modifiers: [.command, .option])
        } label: {
            Label("File options", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
        }
        .menuIndicator(.hidden)
        .help("File options")
        .disabled(document.busy)
    }

    private var progressLabel: LocalizedStringKey {
        if document.saving { return "Saving to task…" }
        return model.busy ? "Checking task…" : "Updating draft…"
    }

    private var editStatus: (label: String, icon: String) {
        if let copied { return (copied.rawValue, "checkmark") }
        if document.hasEdits {
            return draft.saved ? ("Draft saved on this device", "lock.shield") : ("Unsaved edits", "pencil")
        }
        if files.lastSaved == FilePath(path) { return ("Saved to the task", "checkmark") }
        return ("Editing", "pencil")
    }

    @ViewBuilder private var status: some View {
        if document.busy {
            ProgressView(progressLabel).controlSize(.small).padding(6)
        } else if let cleanup = document.cleanup {
            if draft.cleanupBlocked {
                banner(cleanup == .saved ? "Saved to the task. The local draft changed or is missing."
                                         : "The local draft changed or is missing.",
                       action: "Close tab") { document.closing = true }
            } else {
                banner(cleanup == .saved ? "Saved to the task. Couldn’t remove the local draft." : "Couldn’t remove this draft.",
                       action: "Retry cleanup") { self.cleanup(closing: cleanup == .discarded) }
            }
        } else if draft.older != nil || model.comparison != nil {
            banner(draft.older != nil ? "A local draft needs review." : "The task or file changed.",
                   action: "Compare") { comparing = true }
        } else if let problem = model.problem {
            banner(problem, action: "Check again", run: reconcile)
        } else if let warning = draft.warning {
            banner(warning, action: draft.canRetry ? "Retry" : nil) {
                perform { await draft.retry(model) }
            }
        } else if inlineStatus || copied != nil || document.hasEdits || files.lastSaved == FilePath(path) {
            let protected = draft.saved && document.hasEdits
            let status = editStatus
            Label(status.label, systemImage: status.icon)
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, inlineStatus ? 0 : 12).padding(.vertical, height == .compact ? 1 : 5)
                .accessibilityIdentifier(protected ? "editor.protected" : "editor.status")
        }
    }

    private func banner(_ message: String, action: String?, run: @escaping () -> Void) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return layout {
            Label(message, systemImage: "exclamationmark.triangle")
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if let action {
                    Button(action, action: run)
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("document.recoveryAction")
                }
                Button(copied == .contents ? "Copied" : "Copy") { copy(.contents) }
            }
        }
        .font(.callout)
        .padding(10)
        .background(.quaternary)
    }

    private var comparison: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(verbatim: path).font(.headline.monospaced())
                    version("On the task", content: model.comparison?.file.content ?? model.file.content)
                    if model.dirty { version("Your edits", content: model.text) }
                    if let older = draft.older { version("On this device", content: older.text) }
                    Text("Review both versions. Your choice changes only the working copy. Save separately to update the task.")
                        .font(.callout).foregroundStyle(.secondary)
                    if draft.older != nil {
                        if !model.dirty {
                            Button("Use local draft") {
                                draft.useOlderDraft(in: model)
                                document.editing = true
                                comparing = false
                            }.buttonStyle(.borderedProminent)
                            Button("Discard older draft", role: .destructive) {
                                comparing = false
                                document.closing = true
                            }
                        } else {
                            Button("Keep my current edits") {
                                draft.keepCurrentEdits(in: model)
                                comparing = false
                            }.buttonStyle(.borderedProminent)
                        }
                    } else {
                        Button("Keep my edits on the latest version") {
                            if model.adoptLatest() {
                                document.editing = true
                                draft.checkpoint(model, immediately: true)
                            }
                            comparing = false
                        }.buttonStyle(.borderedProminent)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding()
            }
            .navigationTitle("Compare versions")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { comparing = false } }
            }
            #if os(macOS)
            .frame(minWidth: 460, idealWidth: 620, minHeight: 390, idealHeight: 560)
            #endif
        }
        .privacySensitive()
    }

    private func version(_ label: String, content: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.headline).accessibilityAddTraits(.isHeader)
            Text(verbatim: content.isEmpty ? "(Empty file)" : content).font(.callout.monospaced())
                .textSelection(.enabled)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func copy(_ target: CopyTarget) {
        guard files.current === document, !document.invalidated, !model.accessLost else { return }

        let text = target == .path ? path : model.text
        #if os(macOS)
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(text, forType: .string) else { return }
        #else
        UIPasteboard.general.string = text
        #endif

        copied = target
        AccessibilityNotification.Announcement(target.rawValue).post()
    }

    private func perform(_ work: @escaping @MainActor () async -> Void) {
        guard !document.busy, !document.invalidated else { return }
        document.finishing = true
        Task { @MainActor in
            guard !document.invalidated else { return }
            await work()
            document.finishing = false
            if model.accessLost && !document.invalidated { files.invalidate() }
        }
    }

    private func keep() {
        perform {
            if await draft.keepDraft(model) { files.finish(document, closing: true, saved: false) }
        }
    }

    private func cleanup(closing: Bool) {
        perform { await removeDraft(closing: closing, saved: document.cleanup == .saved, allowInteraction: true) }
    }

    private func removeDraft(closing: Bool, saved: Bool, allowInteraction: Bool = false) async {
        if await draft.remove(allowInteraction: allowInteraction) {
            files.finish(document, closing: closing, saved: saved)
        } else {
            document.cleanup = saved ? .saved : .discarded
        }
    }

    private func save(closing: Bool) {
        perform {
            // Preserve the latest copy while waiting for the task. Lack of local
            // protection must never prevent an explicit, authorized server save.
            document.saving = true
            defer { document.saving = false }
            await draft.flush(model)
            guard !document.invalidated, await model.save(using: workspace, scope: draft.scope) else { return }
            await removeDraft(closing: closing, saved: true)
        }
    }

    private func reconcile() {
        perform {
            if await document.reconcile(using: workspace) {
                await removeDraft(closing: false, saved: true)
            }
        }
    }
}
