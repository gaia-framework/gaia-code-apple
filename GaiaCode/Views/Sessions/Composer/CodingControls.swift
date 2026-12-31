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
    var voice: (() -> Void)? = nil
    var typingToCall = false

    @State private var consent: Int?
    @State private var confirmingStop: CodeSession?
    @State private var readingQueue = false
    @State private var connecting: Attachment?
    private struct Attachment: Identifiable {
        let id = UUID()
        let chat: CodeSession
        let draft: String
    }
    @State private var keepFailed = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase

    private var selection: String { model.choice ?? session.model }
    private var hasEdits: Bool { files.hasWork || files.writes.invalidated }
    private var supportsPolicy: Bool {
        !session.isChat && api.isPaired && session.routine == nil && catalog.sessionPermissions == true && session.accessMode != "read"
    }
    private var tools: [String] {
        supportsPolicy ? catalog.approvalTools(for: session.targetId) : []
    }
    private var debugging: Bool {
        model.debugEnabled(session, catalog) || model.permissions(session, catalog).debug
    }
    private var queue: Bool { session.canQueue }
    private var steerable: Bool { catalog.allowsSteer(session) }
    private var steerOnly: Bool { steerable && !queue }
    private var composerIntent: ComposerIntent {
        if steerOnly { return .steer }
        return queue ? .queue : .code
    }
    private var acceptsMedia: Bool { !session.isChat && catalog.offersMedia && !steerOnly }
    private var offersSteer: Bool {
        steerable && !model.stopping && (steerOnly || !model.media.occupied)
    }
    private var canSteer: Bool { model.canSteer(session, catalog: catalog, hasEdits: hasEdits) }
    @State private var modelTitles = CodeModelTitles()

    private var choices: [String] {
        let available = catalog.selectableTurnModels
        return available.contains(session.model) ? available : [session.model] + available
    }

    private func displayName(_ id: String) -> String {
        let models = choices
        return modelTitles.titles(for: models)[id] ?? CodeModelName.menuTitle(id, choices: models)
    }

    private var canDebug: Bool { api.isPaired && model.canDebug(session, catalog) }

    @ViewBuilder private var chooseRepository: some View {
        if session.isChat, session.canContinue, catalog.allowsChat,
           !catalog.targets.isEmpty || catalog.canManageRepositories {
            Button {
                focused = false
                connecting = Attachment(chat: session, draft: model.draft)
            } label: {
                HStack {
                    Label("Choose repository", systemImage: "folder.badge.plus")
                        #if os(macOS)
                        .fixedSize()
                        #endif
                    if let suggestion = catalog.target(id: session.suggestedTargetId) {
                        Text("Suggested · \(suggestion.name)").foregroundStyle(Color.secondary).lineLimit(1)
                    }
                }
            }
            .accessibilityIdentifier("code.chat.attach")
            .disabled(model.busy || model.retry != nil)
            .sheet(item: $connecting) { request in
                CodePrompt(attaching: request.chat, api: api, catalog: catalog, draft: request.draft) { result in
                    connecting = nil
                    if let result {
                        model.acceptAttachment(result, after: request.chat, originalDraft: request.draft, catalog: catalog)
                    }
                    Task { await refresh() }
                }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 8) {
            chooseRepository
            if let warning = model.stopFailure {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .accessibilityIdentifier("turn.stop.failure")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Refresh") { Task { await refresh() } }
                    .buttonStyle(.bordered)
                    .disabled(model.busy)
            }
            if let failure = model.submissionFailure, model.stopFailure == nil || model.retry != nil {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .accessibilityIdentifier("turn.failure")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    if model.stopFailure == nil {
                        Button("Refresh") { Task { await refresh() } }
                    }
                    if model.retry != nil {
                        Button("Retry") { send(replay: true) }
                            .disabled(!model.canRetry(session, catalog: catalog, hasEdits: hasEdits))
                        Button("Keep draft") { model.forgetRetry() }
                    }
                }
                .buttonStyle(.bordered)
                .disabled(model.busy)
            }
            if !compact, supportsPolicy, let permissions = session.permissions, permissions.active {
                sessionPolicy(permissions)
            }
            if session.isActive { running }
            // A typed call message and instructions to the coding agent have
            // different destinations. Show one editor on a phone, keeping
            // Stop available and the coding draft in its session model.
            if !typingToCall && CodingTurnModel.composerAvailable(session, catalog) {
                if hasEdits {
                    pendingEdits
                } else if !steerOnly && model.modelUnavailable(catalog) {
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
                                intent: composerIntent,
                                canSend: model.canSend(session, catalog: catalog, hasEdits: hasEdits),
                                locked: model.busy || model.retry != nil,
                                modelName: displayName(steerOnly ? session.model : selection), debugging: debugging,
                                context: session.isActive ? nil : session, voice: voice, historyInsertion: model.historyInsertion,
                                steer: offersSteer ? { send(steer: true) } : nil, canSteer: canSteer,
                                media: acceptsMedia || model.media.occupied ? model.media : nil,
                                mediaKinds: catalog.attachmentKinds(for: selection),
                                submit: { send() }) {
                    if model.busy {
                        ProgressView().controlSize(.small).padding(.leading, 10)
                    } else if !steerOnly {
                        if !compact || debugging {
                            if session.isChat {
                                Text("Chat").fontWeight(.medium).padding(.leading, 6)
                            } else {
                                ComposerMode(asking: false, switchMode: discuss, queued: queue && !offersSteer, debugging: debugging,
                                             toggleDebug: canDebug && !supportsPolicy ? toggleDebug : nil)
                                    .disabled(model.retry != nil)
                            }
                            Divider().frame(height: 15).padding(.horizontal, 3)
                        }
                        modelPicker.layoutPriority(1)
                        if supportsPolicy && !queue && (canDebug || !tools.isEmpty) {
                            permissionPicker.padding(.leading, 4)
                        }
                    }
                }
            } else if !typingToCall && !session.isActive && model.failure == nil {
                Label("Resolve this task in Changes before continuing.", systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal)
        .padding(.bottom, compact ? 6 : 12)
        .onChange(of: session.version, initial: true) {
            consent = nil
            if let confirmingStop, !session.permitsStopConfirmed(for: confirmingStop) {
                self.confirmingStop = nil
            }
            model.reconcile(session, catalog: catalog)
        }
        // A poll can see the receipt before an interrupted POST finishes.
        .onChange(of: model.busy) {
            if !model.busy && model.retry?.steering == true {
                model.reconcile(session, catalog: catalog)
            }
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
            Button("Cancel", role: .cancel) { consent = nil }
        } message: { _ in
            Text("The agent can run an isolated copy and share variables, output and page text with \(selection). Changing models turns this off.")
        }
    }

    private var permissionPicker: some View {
        CodeDebugPermissions(
            allowed: Binding(
                get: { model.debugEnabled(session, catalog) },
                set: { model.setDebug($0, session: session, catalog: catalog) }
            ),
            permissions: Binding(
                get: { model.permissions(session, catalog) },
                set: { model.select($0, session: session, catalog: catalog) }
            ),
            sessionSupported: true, canDebug: canDebug, tools: tools, compact: true,
            onPresent: { if !compact { focused = false } }
        )
        .disabled(model.retry != nil)
    }

    private func sessionPolicy(_ permissions: CodeSession.Permissions) -> some View {
        let debuggingScope = permissions.autoApprove ? "Debugging and Auto" : "Debugging"
        let scope = permissions.debug ? debuggingScope : "Auto approvals"
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label("\(scope) · Session", systemImage: "checkmark.shield.fill")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .accessibilityIdentifier("turn.sessionScope")
                Spacer(minLength: 4)
                Button("Revoke", role: .destructive) {
                    Task {
                        await model.revoke(session, using: api, catalog: catalog)
                        await refresh()
                    }
                }
                .disabled(model.busy)
                .accessibilityIdentifier("turn.revoke")
                .help("Turn off all session permissions, including queued work")
            }
            if let error = model.revocationError {
                Text(error).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func pendingMessage(for document: WorkingDocument) -> String {
        if !document.canKeepOnDevice {
            if document.draft.older != nil { return "Compare your edits with the local draft before sending." }
            return document.draft.warning ?? "Finish reviewing file edits before sending."
        }
        if keepFailed { return "Couldn’t protect the draft. Your edits are still open." }
        return "Resolve file edits or keep a local draft before sending."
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
                    Text(pendingMessage(for: document))
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading))
                        : AnyLayout(HStackLayout())
                    layout {
                        if catalog.allowsEditing(session) {
                            Button("Review edits") { reopen(document.model.file.path) }
                                .accessibilityIdentifier("turn.reviewEdits")
                        }
                        if document.canKeepOnDevice {
                            let unlock = document.model.dirty && document.draft.needsUnlock
                            Button(unlock ? "Unlock and Keep Draft" : "Keep draft on device") {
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
                if model.stopping {
                    Label("Stopping…", systemImage: "hourglass")
                        .font(.caption.weight(.medium))
                        .accessibilityIdentifier("turn.stop.pending")
                } else {
                    CodeState(item: session)
                        .accessibilityIdentifier("turn.status")
                }
                Text(verbatim: displayName(session.model))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    .help(session.model)
                Spacer(minLength: 0)
                // The last request belongs to the running model, even if
                // the composer is set to another model for a follow-up.
                CodeContextIndicator(session: session) { if !compact { focused = false } }
                if session.canStop {
                    Button(role: .destructive) {
                        confirmingStop = session
                    } label: {
                        Label("Stop", systemImage: "stop.circle.fill")
                            .labelStyle(.iconOnly)
                            .font(.title2)
                            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                            .foregroundStyle(.red)
                            #if os(iOS)
                            .frame(minWidth: 44, minHeight: 44)
                            #else
                            .frame(minWidth: 30, minHeight: 30)
                            #endif
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Stop task")
                    .disabled(model.busy)
                    .accessibilityIdentifier("turn.stop")
                    .confirmationDialog("Stop the current task?", isPresented: Binding(
                        get: { confirmingStop != nil }, set: { if !$0 { confirmingStop = nil } }
                    ), titleVisibility: .visible, presenting: confirmingStop) { requested in
                        Button(session.queuedPrompt?.isEmpty == false ? "Stop both" : "Stop task", role: .destructive) {
                            guard session.permitsStopConfirmed(for: requested) else { return }
                            let confirmed = session
                            Task {
                                await model.stop(confirmed, using: api, catalog: catalog)
                                if model.stopFailure != nil { await refresh() }
                            }
                        }
                    } message: { _ in
                        if session.queuedPrompt?.isEmpty == false {
                            Text("Stopping also cancels the queued follow-up.")
                        }
                    }
                }
            }
            if !compact, let next = session.queuedPrompt, !next.isEmpty {
                let queuedModel = session.queuedModel ?? session.model
                let effort = session.queuedReasoningEffort.map { " · " + CodeReasoning.level($0).title } ?? ""
                let name = queuedModel + effort
                let count = session.queuedAttachments?.count ?? 0
                Button { readingQueue = true } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Label("Up next · \(displayName(queuedModel))\(effort)", systemImage: "clock")
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 4)
                            if count > 0 {
                                Label("\(count)", systemImage: "paperclip").font(.caption).fixedSize()
                            }
                            Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.secondary)
                        }
                        Text(verbatim: next).lineLimit(focused || typeSize.isAccessibilitySize ? 1 : 3).font(.callout)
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
                                if let items = session.queuedAttachments {
                                    SavedCodeAttachments(items, api: api, sessionID: session.id, alignment: .leading)
                                }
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
                .accessibilityLabel(Text("Up next, \(name), \(next)"))
                .accessibilityValue(queuedAttachmentValue(count))
                .accessibilityHint("Read the full queued follow-up")
                .accessibilityIdentifier("turn.queued")
            }
        }
    }

    private func queuedAttachmentValue(_ count: Int) -> String {
        switch count {
        case 0: ""
        case 1: "1 attachment"
        default: "\(count) attachments"
        }
    }

    private var modelPicker: some View {
        let models = choices
        let titles = modelTitles.titles(for: models)
        return CodeModelPicker(
            model: Binding(get: { selection }, set: {
                model.choose($0 == session.model ? nil : $0, for: session, catalog: catalog)
            }),
            models: models, choices: $model.reasoning, catalog: catalog, previous: session,
            identifier: "code.followup.model", compact: true,
            nameForModel: { titles[$0] ?? $0 }, onPresent: { if !compact { focused = false } }
        )
        .disabled(model.retry != nil)
        .onChange(of: model.reasoning.parameter(for: selection, in: catalog, previous: session)) {
            model.clearDebug()
        }
    }

    private func toggleDebug() {
        if debugging {
            model.setDebug(false, session: session, catalog: catalog)
        } else {
            consent = session.version
        }
    }

    private func send(replay: Bool = false, steer: Bool = false) {
        guard scenePhase == .active, !typingToCall,
              let request = model.begin(session, catalog: catalog, hasEdits: hasEdits,
                                        replay: replay, steer: steer, directComposer: true) else { return }
        focused = false
        Task {
            await model.submit(request, using: api, catalog: catalog)
            if model.failure != nil { await refresh() }
        }
    }
}
