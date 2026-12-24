import GaiaSDK
import SwiftUI

struct RebaseView: View {
    @State var model: RebaseViewModel
    let branch: String
    let close: () -> Void
    @State private var confirm = false

    var body: some View {
        Form {
            if let message = model.failure {
                Label(message, systemImage: "exclamationmark.triangle")
            }
            if let preview = model.preview {
                Section("Replay onto \(branch)") {
                    LabeledContent("Task head", value: preview.head)
                    LabeledContent("Original base", value: preview.base)
                    LabeledContent("Target tip", value: preview.target)
                    LabeledContent("Commits", value: String(preview.commits))
                }.textSelection(.enabled)
                if !model.reviewed.isEmpty {
                    Section("Choices in this preview") {
                        ForEach(model.reviewed) { item in
                            Text(verbatim: item.conflict.paths.joined(separator: "\n"))
                            Label(item.side == .task ? "Task commit" : "Target so far", systemImage: "checkmark")
                        }
                    }
                }
                if preview.target == preview.base {
                    Label("This task is already based on the target tip.", systemImage: "checkmark.circle")
                } else if !preview.ready {
                    Section("Resolve conflicts") {
                        Text(
                            "Task keeps the replayed commit. Target keeps the upstream version with earlier commits already replayed."
                        )
                        ForEach(preview.conflicts) { conflict in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(conflict.kind.rawValue.capitalized).font(.caption)
                                Text(verbatim: conflict.paths.joined(separator: "\n")).font(.callout.monospaced())
                                Picker(
                                    "Keep",
                                    selection: Binding(
                                        get: { model.selections[conflict.id] },
                                        set: { model.selections[conflict.id] = $0 })
                                ) {
                                    Text("Choose").tag(nil as CodeRebasePreview.Choice.Side?)
                                    Text("Task").tag(Optional(CodeRebasePreview.Choice.Side.task))
                                    Text("Target").tag(Optional(CodeRebasePreview.Choice.Side.target))
                                }.pickerStyle(.segmented).accessibilityIdentifier("rebase.choice.\(conflict.id)")
                            }
                        }
                        Button("Preview choices") { Task { await model.previewChoices() } }.disabled(!model.canContinue)
                    }
                } else {
                    Section("Ready to apply") {
                        Text("Applying rewrites the task branch. It does not push changes. Run checks again afterward.")
                        Button("Review rebase") { confirm = true }.disabled(!model.canContinue)
                            .confirmationDialog(
                                "Rewrite this task branch?", isPresented: $confirm, titleVisibility: .visible
                            ) {
                                Button("Apply rebase", role: .destructive) {
                                    Task { if await model.approve() { close() } }
                                }
                            } message: {
                                Text(
                                    "Replay \(preview.commits) commits from \(preview.head.prefix(12)) onto \(preview.target.prefix(12)) using these choices?"
                                )
                            }
                    }
                }
            }
            if model.busy { ProgressView("Waiting for the branch…") }
        }
        .formStyle(.grouped)
        .disabled(model.busy)
        .interactiveDismissDisabled(model.busy)
        .navigationTitle("Rebase")
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", action: close).disabled(model.busy) } }
        .task { await model.start() }
    }
}
