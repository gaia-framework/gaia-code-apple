import GaiaSDK
import SwiftUI

/// Native editors can send callbacks before SwiftUI has applied a read-only state.
/// Both editing modes use the same live gate, including during draft cleanup.
@MainActor
struct FileEditorInput {
    let model: FileEditorViewModel
    let draft: EditorDraftViewModel
    let finishing: Binding<Bool>
    var isCurrent: () -> Bool = { true }

    var editable: Bool {
        isCurrent() && draft.ready && draft.older == nil && !model.busy && !model.needsRefresh && !finishing.wrappedValue
    }

    var text: Binding<String> {
        Binding(get: { model.text }, set: { value in
            guard editable else { return }
            model.text = value
            draft.checkpoint(model)
        })
    }
}

struct FileEditorView: View {
    @State private var model: FileEditorViewModel
    @State private var draft: EditorDraftViewModel
    @Environment(\.scenePhase) private var phase
    @State private var discard = false
    @State private var rendered = false
    @State private var finishing = false
    @State private var savedWithDraft = false
    @State private var removalFailed = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var height
    let workspace: any FileEditing
    let expiration: Date?
    let back: () -> Void
    let close: () -> Void

    init(snapshot: CodeSession, file: CodeFile, workspace: any FileEditing,
         scope: EditorDraftScope?, expiration: Date?, back: @escaping () -> Void, close: @escaping () -> Void) {
        _model = State(initialValue: FileEditorViewModel(snapshot: snapshot, file: file))
        _draft = State(initialValue: EditorDraftViewModel(scope: scope))
        self.workspace = workspace
        self.expiration = expiration
        self.back = back
        self.close = close
    }

    private var input: FileEditorInput {
        FileEditorInput(model: model, draft: draft, finishing: $finishing)
    }

    private var fileHeading: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "doc.text").foregroundStyle(.secondary)
            Text(verbatim: model.file.path).font(.system(.callout, design: .monospaced))
                .lineLimit(height == .compact ? 1 : 2).truncationMode(.middle)
                .help(model.file.path)
                .textSelection(.enabled)
            if model.dirty { Text("Edited").font(.caption.weight(.medium)).foregroundStyle(.secondary) }
        }
    }

    var body: some View {
        let compact = height == .compact
        VStack(alignment: .leading, spacing: compact ? 4 : 12) {
            if let problem = model.problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            }
            if !compact { fileHeading }
            if let warning = draft.warning {
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading))
                    : AnyLayout(HStackLayout())
                layout {
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if draft.canRetry {
                        Button("Retry") {
                            finishing = true
                            Task {
                                await draft.retry(model)
                                finishing = false
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .disabled(finishing || model.busy)
                        .accessibilityIdentifier("editor.retry")
                    }
                }
                .padding(10)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
            }
            if let older = draft.older {
                Text("The file changed. This draft is from an earlier revision. Copy any edits you want to keep.")
                ScrollView {
                    Text(verbatim: older.text).font(.body.monospaced()).textSelection(.enabled)
                }
                Button("Discard older draft", role: .destructive) { discard = true }
                    .disabled(finishing)
            } else if draft.saved && draft.warning == nil && !compact {
                Label("Draft saved on this device", systemImage: "lock.shield").font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("editor.protected")
            }
            let format = DocumentFormat(model.file.path)
            if format != .source {
                Picker("Editing mode", selection: $rendered) {
                    Text("Source").tag(false)
                    Text(format == .markdown ? "Page" : "Preview").tag(true)
                }
                .accessibilityIdentifier("editor.mode")
                .labelsHidden()
                .modifier(SessionPickerStyle(compact: typeSize.isAccessibilitySize))
                .frame(maxWidth: 280)
            }
            Group {
                if !rendered {
                    SourceEditor(text: input.text, editable: input.editable)
                        .accessibilityLabel("Edit \(model.file.path)")
                } else if format == .markdown {
                    MarkdownFilePreview(source: model.text, editing: input.editable ? input.text : nil)
                } else {
                    format.preview(model.text)
                }
            }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary).allowsHitTesting(false))
            if model.busy { ProgressView("Waiting for GAIA…") }
        }
        .padding(.horizontal)
        .padding(.vertical, compact ? 4 : nil)
        .navigationTitle("Edit file")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            #if os(iOS)
            if compact {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 8) {
                        fileHeading
                        if draft.saved && draft.warning == nil && draft.older == nil {
                            Image(systemName: "lock.shield")
                                .foregroundStyle(.secondary)
                                .accessibilityLabel("Draft saved on this device")
                                .accessibilityIdentifier("editor.protected")
                        }
                    }
                }
            }
            #endif
            ToolbarItem(placement: .cancellationAction) {
                Button {
                    if model.dirty { discard = true } else { leave() }
                } label: {
                    if model.needsRefresh { Text("Close") }
                    else { Label("Back", systemImage: "chevron.left").accessibilityLabel("Back to files") }
                }.disabled(finishing)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    guard input.editable, model.dirty else { return }
                    finishing = true
                    Task {
                        guard await model.save(using: workspace, scope: draft.scope) else {
                            finishing = false
                            return
                        }
                        if await draft.remove() { close() } else { savedWithDraft = true }
                    }
                }
                .accessibilityIdentifier("editor.save")
                .disabled(!input.editable || !model.dirty)
                .keyboardShortcut("s")
            }
        }
        .interactiveDismissDisabled(model.dirty || finishing)
        .alert("File saved", isPresented: $savedWithDraft) {
            Button("Close") { close() }
        } message: {
            Text("GAIA saved your file, but couldn’t remove the local draft. Check the draft when you reopen this file.")
        }
        .alert("Couldn’t remove local draft", isPresented: $removalFailed) {
            Button("Keep editing", role: .cancel) { removalFailed = false }
            Button("Close without deleting", role: .destructive) {
                finishing = true
                leave()
            }
        } message: {
            Text("This window’s edits will close. The draft on this device may have changed in another window and will be left in place.")
        }
        .confirmationDialog("Discard unsaved changes?", isPresented: $discard, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) {
                guard !finishing else { return }
                finishing = true
                Task {
                    let comparing = draft.older != nil
                    if await draft.remove(allowInteraction: true) {
                        if comparing { finishing = false } else { leave() }
                    } else {
                        finishing = false
                        removalFailed = true
                    }
                }
            }
        }
        .task { await draft.restore(into: model, reason: .edit) }
        .onChange(of: phase) {
            if phase != .active && (!finishing || model.busy) { draft.checkpoint(model, immediately: true) }
        }
        .task(id: expiration) {
            guard let expiration else { return }
            while expiration > Date(), !Task.isCancelled {
                try? await Task.sleep(for: .seconds(min(3600, max(0, expiration.timeIntervalSinceNow))))
            }
            if !Task.isCancelled { model.expire() }
        }
    }

    private func leave() {
        if model.needsRefresh { close() } else { back() }
    }
}
