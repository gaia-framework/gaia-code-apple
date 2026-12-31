import GaiaCodeReview
import GaiaSDK
import SwiftUI

struct TaskHandoffView: View {
    let model: LinkedTasksViewModel
    let destination: CodeSession
    let peer: CodeSession
    @Environment(\.dismiss) private var dismiss
    @FocusState private var editing: Bool
    @State private var instructions = ""
    @State private var chosen: String?
    @State private var reasoning = CodeReasoningPreferences()
    @State private var discard = false
    @State private var blocked = false
    @State private var verified = false
    @State private var checkID = UUID()

    private var local: Bool {
        model.catalog.target(id: destination.targetId)?.local == true
    }

    private var permissionNotice: LocalizedStringKey {
        switch destination.accessMode {
        case "read":
            "This task has read-only access. The agent can inspect code without changing files."
        case "full":
            "This task has full access. Commands may access files and credentials on the host."
        default:
            "The agent can work in the destination checkout under that task’s permissions."
        }
    }

    private var models: [String] {
        LinkedTaskRequest.models(for: destination, catalog: model.catalog)
    }

    private var selected: String { chosen ?? (models.contains(destination.model) ? destination.model : "") }

    private var request: LinkedTaskRequest? {
        LinkedTaskRequest(
            destination, catalog: model.catalog, action: .handoff(prompt: instructions, model: selected),
            reasoningEffort: reasoning.parameter(for: selected, in: model.catalog, previous: destination))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Send to") {
                    Text(destination.repository).font(.headline)
                    Label(destination.branch, systemImage: "arrow.triangle.branch")
                    Text("\(destination.title) · \(destination.host)").foregroundStyle(.secondary)
                    CodeModelPicker(
                        model: Binding(get: { selected }, set: { chosen = $0 }),
                        models: models, choices: $reasoning, catalog: model.catalog,
                        previous: destination, identifier: "linked.model", onPresent: { editing = false })
                }
                Section("Instructions") {
                    TextEditor(text: $instructions).frame(minHeight: 130)
                        .accessibilityLabel("Instructions")
                        .focused($editing)
                        .autocorrectionDisabled()
                    if peer.state == "review", let summary = peer.history?.last?.summary, !summary.isEmpty {
                        Button("Insert summary from \(peer.repository)", systemImage: "text.insert") {
                            instructions = summary
                        }.disabled(!instructions.isEmpty || summary.utf16.count > 4_000)
                    }
                    HStack {
                        Text("\(instructions.utf16.count) / 4,000").font(.caption.monospacedDigit())
                        #if os(iOS)
                        if editing {
                            Spacer()
                            Button("Hide keyboard", systemImage: "keyboard.chevron.compact.down") { editing = false }
                                .labelStyle(.iconOnly).buttonStyle(.borderless)
                        }
                        #endif
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Check for private details. Sending starts a new turn on the destination task.")
                            .foregroundStyle(.secondary)
                        Text(permissionNotice)
                            .foregroundStyle(destination.accessMode == "full" ? Color.orange : Color.secondary)
                    }
                    .font(.callout)
                }
                if local && !verified && !blocked {
                    ProgressView("Checking the destination worktree…")
                }
                if blocked {
                    Label("Couldn’t verify this worktree. Check the agent or refresh the comparison before sending.",
                          systemImage: "exclamationmark.triangle")
                    Button("Check again") { checkID = UUID() }
                }
                if model.busy { ProgressView("Checking destination and sending…") }
            }
            .formStyle(.grouped)
            .navigationTitle("Handoff")
            .disabled(model.busy)
            .scrollDismissesKeyboard(.interactively)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if instructions.isEmpty { dismiss() } else { discard = true } }
                        .disabled(model.busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") {
                        guard let request else { return }
                        Task {
                            if await model.handoff(request) { dismiss() }
                            else { blocked = true }
                        }
                    }
                    .accessibilityLabel("Send handoff")
                    .help("Send handoff")
                    .disabled(request == nil || model.busy || (local && !verified) || blocked)
                }
            }
            .confirmationDialog("Discard handoff instructions?", isPresented: $discard, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { dismiss() }
            }
        }
        .task(id: checkID) {
            guard local else { return }
            blocked = false
            verified = false
            guard model.catalog.verifiesWorktree(destination) else { blocked = true; return }
            let status = try? await model.api.freshness(of: destination)
            guard !Task.isCancelled else { return }
            verified = status == .current
            blocked = !verified
        }
        .interactiveDismissDisabled(model.busy || !instructions.isEmpty)
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 520)
        #endif
    }
}
