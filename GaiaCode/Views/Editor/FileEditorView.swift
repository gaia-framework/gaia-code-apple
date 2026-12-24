import GaiaSDK
import SwiftUI

struct FileEditorView: View {
    @State private var model: FileEditorViewModel
    @State private var draft: EditorDraftViewModel
    @Environment(\.scenePhase) private var phase
    @State private var discard = false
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

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let problem = model.problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            }
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: "doc.text").foregroundStyle(.secondary)
                Text(verbatim: model.file.path).font(.system(.callout, design: .monospaced))
                    .lineLimit(2).truncationMode(.middle)
                    .help(model.file.path)
                    .textSelection(.enabled)
                if model.dirty { Text("Edited").font(.caption.weight(.medium)).foregroundStyle(.secondary) }
            }
            if let warning = draft.warning {
                Text(warning).font(.caption).foregroundStyle(.secondary)
            } else if let older = draft.older {
                Text("The file changed. This draft is from an earlier revision. Copy any edits you want to keep.")
                ScrollView {
                    Text(verbatim: older.text).font(.body.monospaced()).textSelection(.enabled)
                }
                Button("Discard older draft", role: .destructive) { discard = true }
            } else if draft.saved {
                Label("Draft saved on this device", systemImage: "lock.shield").font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("editor.protected")
            }
            SourceEditor(text: $model.text)
                .disabled(model.busy || !draft.ready || draft.older != nil)
                .accessibilityLabel("Edit \(model.file.path)")
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary).allowsHitTesting(false))
            if model.busy { ProgressView("Waiting for GAIA…") }
        }
        .padding()
        .navigationTitle("Edit file")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button {
                    if model.dirty { discard = true } else { leave() }
                } label: {
                    if model.needsRefresh { Text("Close") }
                    else { Label("Files", systemImage: "chevron.left").accessibilityLabel("Back to files") }
                }.disabled(model.busy)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    Task {
                        if await model.save(using: workspace, scope: draft.scope) {
                            await draft.remove()
                            close()
                        }
                    }
                }
                .accessibilityIdentifier("editor.save")
                .disabled(!draft.ready || !model.dirty || model.busy || model.needsRefresh)
                .keyboardShortcut("s")
            }
        }
        .interactiveDismissDisabled(model.dirty || model.busy)
        .confirmationDialog("Discard unsaved changes?", isPresented: $discard, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) {
                Task {
                    let comparing = draft.older != nil
                    if await draft.remove(), !comparing { leave() }
                }
            }
        }
        .task { await draft.restore(into: model) }
        .onChange(of: model.text) { draft.checkpoint(model) }
        .onChange(of: phase) {
            if phase != .active && !model.busy { draft.checkpoint(model, immediately: true) }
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
