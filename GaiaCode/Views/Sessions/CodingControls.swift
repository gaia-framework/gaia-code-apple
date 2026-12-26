import GaiaCodeReview
import GaiaSDK
import SwiftUI

/// Coding actions never send through the read-only discussion endpoint.
struct CodingControls: View {
    let api: CodeSessionsClient
    let session: CodeSession
    let catalog: CodeCapabilities
    let files: SessionFiles
    @Bindable var model: CodingTurnModel
    @FocusState.Binding var focused: Bool
    let compact: Bool
    let discuss: (() -> Void)?
    let reopen: (String) -> Void
    let refresh: () async -> Void

    @State private var consent: Int?
    @State private var stopVersion: Int?
    @State private var readingQueue = false
    @State private var keepFailed = false

    private var selection: String { model.choice ?? session.model }
    private var hasEdits: Bool { files.hasWork || files.writes.invalidated }
    private var debugging: Bool { model.debugEnabled(session, catalog) }
    private var queue: Bool { session.canQueue }
    private var choices: [String] { catalog.selectableTurnModels }
    private var canDebug: Bool { api.isPaired && model.canDebug(session, catalog) }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 8) {
            if let failure = model.failure {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Refresh") { Task { await refresh() } }
                    if model.retry != nil {
                        Button("Retry") { send(replay: true) }
                            .disabled(!model.canRetry(session, catalog: catalog, hasEdits: hasEdits))
                        Button("Keep draft") { model.forgetRetry() }
                    }
                }
                .buttonStyle(.bordered)
                .disabled(model.busy)
            }
            if session.isActive {
                running
            }
            if CodingTurnModel.routeAvailable(session, catalog) {
                if hasEdits {
                    pendingEdits
                } else if model.modelUnavailable(catalog) {
                    Label("This model is unavailable. Choose another model.", systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if model.length >= CodingTurnModel.limit - 200 {
                    Text("\(model.length) / \(CodingTurnModel.limit)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(model.length > CodingTurnModel.limit ? Color.red : .secondary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                MessageComposer(draft: $model.draft, focused: $focused, active: true, compact: compact,
                                intent: queue ? .queue : .code,
                                canSend: model.canSend(session, catalog: catalog, hasEdits: hasEdits),
                                locked: model.busy || model.retry != nil, modelName: selection, debugging: debugging,
                                submit: { send() }) {
                    if model.busy {
                        ProgressView().controlSize(.small).padding(.leading, 10)
                    } else {
                        if !compact || debugging {
                            ComposerMode(asking: false, switchMode: discuss, queued: queue, debugging: debugging,
                                         toggleDebug: canDebug ? toggleDebug : nil)
                                .disabled(model.retry != nil)
                            Divider().frame(height: 15).padding(.horizontal, 3)
                        }
                        modelPicker
                        CodeContextIndicator(session: session) { focused = false }
                    }
                }
            } else if !session.isActive && model.failure == nil {
                Label("Resolve this task in Changes before continuing.", systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal)
        .padding(.bottom, compact ? 6 : 12)
        .onChange(of: session.version, initial: true) {
            consent = nil
            stopVersion = nil
            model.reconcile(session, catalog: catalog)
        }
        // A routine progress update can advance the version while the user reads.
        .onChange(of: [session.attempt, session.queuedPrompt, session.queuedModel]) {
            readingQueue = false
        }
        .onChange(of: canDebug) {
            consent = nil
            model.reconcile(session, catalog: catalog)
        }
        .alert("Allow agent debugging this turn?", isPresented: Binding(
            get: { consent != nil }, set: { if !$0 { consent = nil } }
        ), presenting: consent) { version in
            Button("Allow for this turn") {
                guard version == session.version, canDebug else { return }
                model.setDebug(true, session: session, catalog: catalog)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The agent can run an isolated copy and share variables, output and page text with \(selection). Changing models turns this off.")
        }
    }

    @ViewBuilder private var pendingEdits: some View {
        if files.writes.invalidated {
            Button("Refresh file access", systemImage: "arrow.clockwise") { Task { await refresh() } }
        } else if let document = files.pendingEdit {
            if document.busy {
                Label("Updating file…", systemImage: "doc.badge.ellipsis")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text(keepFailed ? "Couldn’t protect the draft. Your edits are still open."
                         : "Resolve file edits or keep a local draft before sending.")
                        .font(.callout).foregroundStyle(.secondary)
                    HStack {
                        if catalog.allowsEditing(session) {
                            Button("Review edits") { reopen(document.model.file.path) }
                                .accessibilityIdentifier("turn.reviewEdits")
                        }
                        if document.cleanup == nil {
                            Button("Keep draft on device") {
                                Task { keepFailed = !(await files.keepOnDevice(document)) }
                            }
                            .accessibilityHint("Close this file without sending the edits to the task.")
                            .accessibilityIdentifier("turn.keepDraft")
                        }
                    }
                    .buttonStyle(.bordered)
                }
                .onChange(of: document.id) { keepFailed = false }
            }
        }
    }

    @ViewBuilder private var running: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                CodeState(item: session)
                Text(verbatim: Self.shortName(session.model))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    .help(session.model)
                Spacer(minLength: 0)
                if session.canStop {
                    Button("Stop", systemImage: "stop.circle") { stopVersion = session.version }
                        .buttonStyle(.borderless)
                        .disabled(model.busy)
                        .accessibilityIdentifier("turn.stop")
                        .confirmationDialog("Stop the current task?", isPresented: Binding(
                            get: { stopVersion != nil }, set: { if !$0 { stopVersion = nil } }
                        ), titleVisibility: .visible, presenting: stopVersion) { version in
                            Button(session.queuedPrompt?.isEmpty == false ? "Stop both" : "Stop task", role: .destructive) {
                                guard version == session.version else { return }
                                Task {
                                    await model.stop(session, using: api, catalog: catalog)
                                    if model.failure != nil { await refresh() }
                                }
                            }
                        } message: { _ in
                            if session.queuedPrompt?.isEmpty == false {
                                Text("Stopping also cancels the queued follow-up.")
                            }
                        }
                }
            }
            if let next = session.queuedPrompt, !next.isEmpty {
                let queuedModel = session.queuedModel ?? session.model
                let name = queuedModel + (session.queuedReasoningEffort.map { " · " + CodeReasoning.level($0).title } ?? "")
                Button { readingQueue = true } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Label("Up next · \(Self.shortName(name))", systemImage: "clock")
                                .font(.subheadline.weight(.medium))
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.secondary)
                        }
                        Text(verbatim: next).lineLimit(3).font(.callout)
                    }
                    .padding(12)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .sheet(isPresented: $readingQueue) {
                    NavigationStack {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                Label(name, systemImage: "cpu").font(.subheadline).foregroundStyle(.secondary)
                                Text(verbatim: next).textSelection(.enabled)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                        }
                        .navigationTitle("Up next")
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { readingQueue = false }.accessibilityIdentifier("turn.queued.done")
                            }
                        }
                    }
                    .privacySensitive()
                    #if os(macOS)
                    .frame(minWidth: 400, idealWidth: 520, minHeight: 220, idealHeight: 340)
                    #else
                    .presentationDetents([.medium, .large])
                    #endif
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Up next, \(name), \(next)"))
                .accessibilityHint("Read the full queued follow-up")
                .accessibilityIdentifier("turn.queued")
            }
        }
    }

    @ViewBuilder private var modelPicker: some View {
        if catalog.reasoningEfforts != nil {
            let models = choices.contains(session.model) ? choices : [session.model] + choices
            CodeModelPicker(
                model: Binding(get: { selection }, set: {
                    model.choose($0 == session.model ? nil : $0, for: session, catalog: catalog)
                }),
                models: models, choices: $model.reasoning, catalog: catalog, previous: session,
                identifier: "code.followup.model", compact: true, onPresent: { focused = false }
            )
            .disabled(model.retry != nil)
            .onChange(of: model.reasoning.parameter(for: selection, in: catalog, previous: session)) {
                model.clearDebug()
            }
        } else if !choices.isEmpty || model.modelUnavailable(catalog) {
            Menu {
                Section(queue ? "Model for the follow-up" : "Model for the next turn") {
                    if !choices.contains(session.model) {
                        Button("Keep current · \(session.model)") {
                            model.choose(nil, for: session, catalog: catalog)
                        }
                    }
                    ForEach(choices, id: \.self) { name in
                        let title = Self.menuTitle(name, choices: choices)
                        Button {
                            model.choose(name == session.model ? nil : name, for: session, catalog: catalog)
                        } label: {
                            if selection == name {
                                Label { Text(verbatim: title) } icon: { Image(systemName: "checkmark") }
                            } else {
                                Text(verbatim: title)
                            }
                        }
                        .accessibilityIdentifier(name)
                        .accessibilityAddTraits(selection == name ? .isSelected : [])
                        .help(name)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(verbatim: Self.shortName(selection))
                        .lineLimit(1).truncationMode(.middle)
                    Image(systemName: "chevron.down").font(.caption2.bold())
                }
                .font(.subheadline.weight(.medium))
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                #if os(iOS)
                .frame(minHeight: 44)
                #else
                .frame(minHeight: 28)
                #endif
                .contentShape(Rectangle())
            }
            #if os(macOS)
            .menuStyle(.borderlessButton)
            #else
            .buttonStyle(.plain)
            #endif
            .menuIndicator(.hidden)
            .disabled(model.retry != nil)
            .accessibilityIdentifier("turn.model")
            .accessibilityLabel(queue ? "Follow-up model" : "Task model")
            .accessibilityValue(Text(verbatim: selection))
            .help(selection)
        } else {
            Text(verbatim: Self.shortName(selection))
                .lineLimit(1).truncationMode(.middle)
                .font(.callout).foregroundStyle(.secondary)
                .accessibilityLabel(queue ? "Follow-up model, \(selection)" : "Task model, \(selection)")
                .help(selection)
        }
    }

    private func toggleDebug() {
        if debugging {
            model.setDebug(false, session: session, catalog: catalog)
        } else {
            consent = session.version
        }
    }

    private func send(replay: Bool = false) {
        guard let request = model.begin(session, catalog: catalog, hasEdits: hasEdits, replay: replay) else { return }
        focused = false
        Task {
            await model.submit(request, using: api, catalog: catalog)
            if model.failure != nil { await refresh() }
        }
    }

    /// Preserve exact IDs when a provider prefix or alias distinguishes two options.
    static func menuTitle(_ value: String, choices: [String]) -> String {
        let title = shortName(value)
        return choices.contains { $0 != value && shortName($0) == title } ? value : title
    }

    static func shortName(_ value: String) -> String {
        let name = value.split(separator: "/").last.map(String.init) ?? value
        guard !name.isEmpty else { return "Default" }
        let parts = name.split(separator: "-")
        guard let family = parts.first, ["gpt", "claude", "gemini"].contains(family),
              parts.count > 1 else { return name }
        if family == "gpt" {
            return (["GPT-" + parts[1]] + parts.dropFirst(2).map { $0.capitalized }).joined(separator: " ")
        }
        return parts.map { $0.capitalized }.joined(separator: " ")
    }
}
