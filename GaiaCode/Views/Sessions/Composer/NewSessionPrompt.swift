import GaiaCodeReview
import GaiaSDK
import SwiftUI

/// Keep the original composer mounted so cancelling voice restores the
/// inspected target, model, effort and one-time permissions exactly.
struct NewSessionPrompt: View {
    let workspace: CodeWorkspaceClient
    let catalog: CodeCapabilities
    var onInteraction: () -> Void = {
        // A standalone prompt has no session access timer to refresh.
    }
    let done: (CodeSession?) -> Void

    @Environment(\.codeSpeech) private var speech
    @State private var pending: VoiceCallModel?
    @State private var transferred = false
    @State private var loadFailed = false

    var body: some View {
        CodePrompt(
            api: workspace.sessions, targets: catalog.targets, item: nil, model: catalog.model,
            models: catalog.selectableModels, catalog: catalog,
            voiceTask: speech?.callingChoice == nil || speech?.call?.busy == true ? nil : prepare,
            onInteraction: onInteraction,
            done: done
        )
        .opacity(pending == nil ? 1 : 0)
        .accessibilityHidden(pending != nil)
        .allowsHitTesting(pending == nil)
        .overlay {
            if let pending, let speech, case .newTask(let options) = pending.destination {
                VStack(alignment: .leading, spacing: 0) {
                    if let target = catalog.target(id: options.targetId) {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("\(target.name) · \(options.baseBranch ?? target.branch) · \(target.host)", systemImage: "folder")
                                .font(.headline)
                            if let branch = options.branchName {
                                LabeledContent("Task branch", value: branch)
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .padding()
                    }
                    if pending.busy || pending.preparing {
                        VoiceCallBar(workspace: workspace, speech: speech, call: pending,
                                     permissions: options.permissions, cancel: close)
                    } else {
                        HStack {
                            Button("Back to draft", action: close)
                            Spacer()
                            Button("Call again") { pending.preparing = true }
                                .disabled(pending.sessionID != nil)
                        }
                        .padding()
                        if let problem = pending.error {
                            Text(problem).foregroundStyle(.secondary).padding(.horizontal)
                        }
                    }
                    ReadingTimeline(revision: pending.messages.count) {
                        if pending.messages.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Label("Start a task by voice", systemImage: "waveform")
                                    .font(.headline)
                                Text("Try “Code task, run the tests and explain any failures.”")
                                Text("When the task starts, this conversation continues in Activity.")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                        } else {
                            VoiceTranscript(call: pending, speech: speech).padding()
                        }
                    }
                    if pending.sessionID != nil {
                        ProgressView("Opening session…").padding()
                    }
                }
                .task(id: pending.sessionID) {
                    if let id = pending.sessionID { await open(id, call: pending) }
                }
            }
        }
        .interactiveDismissDisabled(pending?.busy == true)
        .onDisappear { if !transferred { close() } }
        .alert("Task submitted", isPresented: $loadFailed) {
            Button("Retry") {
                if let pending, let id = pending.sessionID { Task { await open(id, call: pending) } }
            }
            Button("Back to sessions", role: .cancel) { close(); done(nil) }
        } message: {
            Text("GAIA created this task, but its details couldn’t load. Retry opening it or find it in the session list.")
        }
    }

    private func prepare(_ options: CodeSpeech.NewTask) {
        guard pending == nil, speech?.call?.busy != true else { return }
        speech?.stop()
        pending = VoiceCallModel(newTask: options)
    }

    private func close() {
        pending?.end()
        if speech?.call === pending { speech?.call = nil }
        pending = nil
    }

    private func open(_ id: String, call: VoiceCallModel) async {
        guard pending === call, speech?.workspace != nil else { return }
        do {
            let item = try await workspace.sessions.detail(id: id)
            guard pending === call, !Task.isCancelled, speech?.workspace != nil else { return }
            guard item.id == id else { throw NetworkError.invalidResponse }
            transferred = true
            done(item)
        } catch {
            guard pending === call, !Task.isCancelled, speech?.workspace != nil else { return }
            loadFailed = true
        }
    }
}
