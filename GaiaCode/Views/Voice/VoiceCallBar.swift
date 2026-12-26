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
    @State private var settings = false
    @State private var typing = false
    @FocusState private var editing: Bool

    private var model: CodeSpeech.Model? {
        speech.catalog?.calls.first { $0.id == speech.callingChoice?.id }
    }

    private var title: String {
        guard let model, let choice = speech.preferences.call else { return "Saved calls" }
        let voice = model.voices.first { $0.id == choice.voice }?.label ?? choice.voice
        return "\(model.label) · \(voice)"
    }

    var body: some View {
        if call.busy || call.preparing || call.error != nil {
            VStack(alignment: .leading, spacing: 6) {
                if call.busy {
                    active
                    if typing, call.active, model?.textInput == true { textInput }
                } else if call.preparing {
                    setup
                }
                if let problem = call.error {
                    HStack {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Dismiss", systemImage: "xmark") { call.error = nil }
                            .labelStyle(.iconOnly)
                    }
                }
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(0.065))
            .sheet(isPresented: $settings) { CodeSettingsView(model: speech) }
            .onChange(of: call.active) {
                if !call.active { editing = false; typing = false }
            }
            .privacySensitive()
            Divider()
        }
    }

    @ViewBuilder private var setup: some View {
        HStack {
            Label(title, systemImage: "headphones")
                .font(.callout.weight(.semibold)).lineLimit(1)
            Spacer(minLength: 4)
            Button("Settings", systemImage: "gearshape") { settings = true }
                .accessibilityIdentifier("voice.settings")
                .labelStyle(.iconOnly)
            Button("Close voice controls", systemImage: "xmark") {
                call.preparing = false
                speech.stop()
                cancel?()
            }
            .accessibilityIdentifier("voice.close")
            .labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .controlSize(.large)

        if let model, let choice = speech.preferences.call {
            Text("“Code task,” followed by a request, submits work with current permissions. GAIA shares task history and input with \(SpeechOptions.displayName(model.provider)) and saves transcripts and assistant audio.")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            if permissions?.active == true {
                Text([permissions?.debug == true ? "Session debugging on" : nil,
                      permissions?.autoApprove == true ? "Eligible tools auto-approved" : nil]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption.weight(.semibold))
            }
            HStack {
                helpMenu
                Spacer()
                Button("Start call", systemImage: "phone.fill") {
                    speech.startCall(call, choice: choice)
                }
                .buttonStyle(.borderedProminent)
                .disabled(call.loading || speech.call?.busy == true)
                .accessibilityIdentifier("voice.start")
            }
        } else if let catalog = speech.catalog, !SpeechOptions(catalog.calls).providers.isEmpty {
            Text("Your voice provider is unavailable. Choose another provider in Settings to start a call.")
                .font(.callout)
        } else {
            Text("No voice models are configured. You can still open saved conversations.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var helpMenu: some View {
        Menu("Voice commands", systemImage: "questionmark.circle") {
            Text("“Code task,” then your request, starts work.")
            Text("“Code status” asks for progress.")
            Text("“Code answer,” then your reply, answers a pending question.")
            Text("Say “Approve” or “Reject” with the exact confirmation phrase when prompted for a tool.")
            Text("Publication requires on-screen approval.")
            if model?.textInput != true { Text("This model only accepts microphone input.") }
        }
        .font(.callout)
        .help("Voice commands")
    }

    private var active: some View {
        HStack(spacing: 8) {
            if call.state == .connecting || call.state == .ending {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: call.muted ? "mic.slash.fill" : "waveform")
                    .foregroundStyle(.tint)
            }
            Text(call.muted && call.state == .listening ? "Muted" : call.state.rawValue)
                .font(.callout.weight(.medium))
                .lineLimit(1)
                .accessibilityIdentifier("voice.state")
            Spacer(minLength: 0)
            if let returnToChat {
                Button("Open conversation", systemImage: "bubble.left") { returnToChat() }
                    .labelStyle(.iconOnly)
                    .accessibilityIdentifier("voice.conversation")
                    .help("Open conversation")
            } else {
                helpMenu
                    .labelStyle(.iconOnly)
                    .menuIndicator(.hidden)
                    .frame(minWidth: 32)
                if model?.textInput == true {
                    Button("Type to call", systemImage: typing ? "keyboard.chevron.compact.down" : "keyboard") {
                        typing.toggle()
                        editing = typing
                    }
                    .labelStyle(.iconOnly)
                    .accessibilityIdentifier("voice.keyboard")
                    .disabled(call.state != .listening)
                }
            }
            Button(call.muted ? "Unmute" : "Mute", systemImage: call.muted ? "mic.fill" : "mic.slash.fill") {
                call.toggleMute()
            }
            .labelStyle(.iconOnly)
            .help(call.muted ? "Unmute" : "Mute")
            .disabled(call.state != .listening)
            .accessibilityIdentifier("voice.mute")
            Button("End call", systemImage: "phone.down.fill", role: .destructive) { call.end() }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .foregroundStyle(.white)
                .help("End call")
                .disabled(!call.active)
                .accessibilityIdentifier("voice.end")
        }
        .buttonStyle(.bordered)
        #if os(iOS)
        .controlSize(.large)
        #else
        .controlSize(.regular)
        #endif
        .buttonBorderShape(.circle)
    }

    private var textInput: some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack {
                TextField("Message the voice assistant", text: $call.draft, axis: .vertical)
                    .lineLimit(1...3)
                    .textFieldStyle(.roundedBorder)
                    .focused($editing)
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
                .disabled(!call.canSend)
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
