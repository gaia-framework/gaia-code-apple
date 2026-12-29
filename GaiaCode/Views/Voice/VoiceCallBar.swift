import GaiaSDK
import SwiftUI

/// The call owns no navigation. Activity, questions, approvals and the normal
/// coding draft remain available while the voice transport is running.
struct VoiceCallBar: View {
    let workspace: CodeWorkspaceClient
    let speech: CodeSpeechSettings
    @Bindable var call: VoiceCallModel
    let permissions: CodeSession.Permissions?
    var returnToChat: (() -> Void)?
    var cancel: (() -> Void)?
    var editingChanged: ((Bool) -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize
    #if os(iOS)
    @Environment(\.verticalSizeClass) private var height
    #endif
    @State private var settings = false
    @State private var commands = false
    @State private var typing = false
    @FocusState private var editing: Bool

    private var model: CodeSpeech.Model? {
        speech.catalog?.calls.first { $0.id == speech.callingChoice?.id }
    }

    private var shortWindow: Bool {
        #if os(iOS)
        height == .compact
        #else
        false
        #endif
    }

    // Keep the field's identity and first responder when rotating with a
    // draft open. In landscape the keyboard leaves room for just one row.
    private var callLayout: AnyLayout {
        shortWindow
            ? AnyLayout(HStackLayout(spacing: 12))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
    }

    private var title: String {
        guard let model, let choice = speech.callingChoice else { return "Saved calls" }
        let voice = model.voices.first { $0.id == choice.voice }?.label ?? choice.voice
        return "\(model.label) · \(voice)"
    }

    var body: some View {
        if call.busy || call.preparing || call.error != nil {
            VStack(alignment: .leading, spacing: 6) {
                if call.busy {
                    callLayout {
                        active
                        if typing, call.state == .listening, model?.textInput == true {
                            textInput
                                .onChange(of: editing) { editingChanged?(editing) }
                                .onDisappear { editingChanged?(false) }
                        }
                    }
                } else if call.preparing {
                    setup
                }
                if let problem = call.error {
                    HStack {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        icon("Dismiss", symbol: "xmark") { call.error = nil }
                    }
                }
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(0.065))
            .sheet(isPresented: $settings) { CodeSettingsView(model: speech) }
            .popover(isPresented: $commands) {
                VoiceCommandGuide(call: call, microphoneOnly: model?.textInput != true)
            }
            .onChange(of: call.active) {
                if !call.active { editing = false; typing = false; commands = false }
            }
            .onChange(of: call.state) {
                // Preserve the unsent draft, but don't summon the keyboard
                // over another app action after audio becomes available again.
                if call.state != .listening { typing = false }
            }
            .privacySensitive()
            Divider()
        }
    }

    @ViewBuilder private var setup: some View {
        HStack(spacing: 4) {
            Label(title, systemImage: "headphones")
                .font(.callout.weight(.semibold)).lineLimit(2)
                .help(title)
            Spacer(minLength: 4)
            icon("Settings", symbol: "gearshape") { settings = true }
                .accessibilityIdentifier("voice.settings")
            icon("Close voice controls", symbol: "xmark") {
                call.preparing = false
                speech.stop()
                cancel?()
            }
            .accessibilityIdentifier("voice.close")
        }

        if let model, let choice = speech.callingChoice {
            // Keep Start and Close reachable even in a short window at larger text sizes.
            ViewThatFits(in: .vertical) {
                disclosure(model).fixedSize(horizontal: false, vertical: true)
                ScrollView { disclosure(model) }
                    .scrollIndicators(.visible)
            }
            .frame(maxHeight: typeSize.isAccessibilitySize ? 132 : 108, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                commandButton(compact: typeSize >= .xLarge)
                    #if os(iOS)
                    .controlSize(.large)
                    #endif
                Spacer(minLength: 0)
                Button("Start call", systemImage: "phone.fill") {
                    speech.startCall(call, choice: choice)
                }
                .buttonStyle(.borderedProminent)
                #if os(iOS)
                .controlSize(.large)
                #endif
                .layoutPriority(1)
                .disabled(call.loading || speech.loading || speech.call?.busy == true)
                .accessibilityIdentifier("voice.start")
            }
        } else if speech.loading {
            ProgressView("Loading voices…").controlSize(.small)
        } else if speech.status != nil {
            Button("Retry loading voices", systemImage: "arrow.clockwise") {
                Task { await speech.reload() }
            }
        } else if let catalog = speech.catalog, !SpeechOptions(catalog.calls).providers.isEmpty {
            Text("Your voice provider is unavailable. Choose another provider in Settings to start a call.")
                .font(.callout)
        } else {
            Text("No voice models are configured. You can still open saved conversations.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func icon(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                #if os(iOS)
                .frame(minWidth: 44, minHeight: 44)
                #else
                .frame(minWidth: 28, minHeight: 28)
                #endif
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(title)
    }

    private func disclosure(_ model: CodeSpeech.Model) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("“Code task” starts work with current permissions. \(SpeechOptions.displayName(model.provider)) receives task history and input. GAIA saves transcripts and assistant audio.")
                .font(.subheadline)
            if permissions?.active == true {
                Text([permissions?.debug == true ? "Session debugging on" : nil,
                      permissions?.autoApprove == true ? "Eligible tools auto-approved" : nil]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption.weight(.semibold))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func commandButton(compact: Bool) -> some View {
        Button { commands = true } label: {
            if compact {
                Label("Voice commands", systemImage: "questionmark.circle").labelStyle(.iconOnly)
            } else {
                Label("Voice commands", systemImage: "questionmark.circle")
                    .font(.callout).multilineTextAlignment(.leading)
            }
        }
        .accessibilityIdentifier("voice.commands")
        .help("Voice commands")
    }

    private var active: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                status.fixedSize()
                Spacer(minLength: 0)
                controls.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                status
                controls.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private var status: some View { CallStatus(call: call) }

    private var controls: some View {
        HStack(spacing: 6) {
            if let returnToChat {
                Button("Open conversation", systemImage: "bubble.left") { returnToChat() }
                    .labelStyle(.iconOnly)
                    .accessibilityIdentifier("voice.conversation")
                    .help("Open conversation")
            } else {
                commandButton(compact: true)
                if model?.textInput == true {
                    let keyboardLabel = typing ? "Hide call keyboard" : "Type to call"
                    Button(keyboardLabel, systemImage: typing ? "keyboard.chevron.compact.down" : "keyboard") {
                        typing.toggle()
                    }
                    .labelStyle(.iconOnly)
                    .help(keyboardLabel)
                    .accessibilityIdentifier("voice.keyboard")
                    .disabled(call.state != .listening)
                }
            }
            CallActions(call: call)
        }
        .buttonStyle(.bordered)
        #if os(iOS)
        .controlSize(.large)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        #else
        .controlSize(.regular)
        #endif
        .buttonBorderShape(.circle)
    }

    private var textInput: some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack {
                TextField("Message the voice assistant", text: $call.draft, axis: .vertical)
                    .lineLimit(1...(shortWindow ? 2 : 3))
                    .textFieldStyle(.roundedBorder)
                    .focused($editing)
                    .onAppear { editing = true }
                    .disabled(call.pendingText != nil)
                    .accessibilityIdentifier("voice.text")
                Button("Send to call", systemImage: "arrow.up") {
                    call.enqueue()
                    editing = false
                    typing = false
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.circle)
                #if os(iOS)
                .controlSize(.large)
                #endif
                .disabled(!call.canSend)
                .help("Send to call")
                .accessibilityIdentifier("voice.send")
            }
            let length = call.prompt.utf16.count
            if length > 3800 {
                Text("\(length) / 4,000")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(length > 4000 ? Color.red : .secondary)
            }
        }
    }
}

/// A menu of static text clips the longer commands and reads as disabled actions.
private struct VoiceCommandGuide: View {
    let call: VoiceCallModel
    let microphoneOnly: Bool
    @Environment(\.dismiss) private var dismiss

    private var done: some View {
        Button("Done") { dismiss() }
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("voice.commands.done")
    }

    var body: some View {
        #if os(macOS)
        VStack(spacing: 0) {
            HStack {
                Text("Voice commands").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                done
            }
            .padding()
            Divider()
            guide
        }
        .buttonStyle(.automatic)
        .controlSize(.regular)
        .frame(width: 390, height: 510)
        #else
        NavigationStack {
            guide
                .navigationTitle("Voice commands")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { done }
                }
        }
        .frame(idealWidth: 390, idealHeight: 560)
        .presentationDetents([.large])
        #endif
    }

    private var guide: some View {
        VStack(spacing: 0) {
            // On a phone the guide covers the microphone controls in Activity.
            VoiceDecisionBar(call: call, prefix: "voice.commands")
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    section("Tasks", icon: "terminal") {
                        Text("**“Code task”** followed by your request starts work.")
                        Text("**“Code steer”** guides the current task.")
                        Text("**“Code status”** asks for progress.")
                        Text("**“Code answer”** followed by a reply answers a single question.")
                        Text("When GAIA reads back a task, update or answer, check what it heard. Say **“confirm instruction”** or **“cancel instruction”**.")
                    }
                    Divider()
                    section("Grouped questions", icon: "questionmark.bubble") {
                        Text("**“Code answer”** saves a draft for the spoken question. **“Code skip question”** leaves it unanswered. Both move to the next question.")
                        Text("Say **“Code question two”** to jump to a question by number, or use **“Code previous question”** and **“Code next question.”**")
                        Text("Say **“Code review answers”** to check your voice drafts, then **“Code submit answers”** to send them together.")
                        Text("Changes typed in the question sheet stay on this device. Use Submit all there to include them.")
                            .foregroundStyle(.secondary)
                    }
                    Divider()
                    section("Approvals", icon: "checkmark.shield") {
                        Text("Say **“Approve”** or **“Reject”** with the exact confirmation phrase when prompted for a tool.")
                        Text("Publication requires on-screen approval.")
                    }
                    if microphoneOnly { Text("This model only accepts microphone input.") }
                }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
        }
    }

    private func section<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(title, systemImage: icon)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }
}
