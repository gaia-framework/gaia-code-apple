import SwiftUI

/// Keep the call reachable when a decision sheet covers the conversation.
/// This view observes the current transport. Dismissing it never ends a call.
struct VoiceDecisionBar: View {
    let call: VoiceCallModel
    var prefix = "voice.sheet"

    var body: some View {
        if call.busy {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    CallStatus(call: call).fixedSize()
                    Spacer(minLength: 0)
                    actions
                }
                VStack(alignment: .leading, spacing: 4) {
                    CallStatus(call: call).fixedSize(horizontal: false, vertical: true)
                    actions.frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 5)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
        }
    }

    private var actions: some View {
        HStack(spacing: 6) {
            CallActions(call: call, prefix: prefix)
        }
        .buttonStyle(.bordered)
        #if os(iOS)
        .controlSize(.large)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        #endif
        .buttonBorderShape(.circle)
        .fixedSize()
    }
}

struct CallStatus: View {
    let call: VoiceCallModel

    private var label: String {
        if call.reconnecting && call.active { return "Reconnecting…" }
        if call.muted && call.state == .listening { return "Muted" }
        return call.state.rawValue
    }

    var body: some View {
        #if os(iOS)
        if call.audioPaused && call.state == .listening {
            Button("Resume audio", systemImage: "play.fill") {
                call.resumeAudio()
            }
            .font(.callout.weight(.medium))
            .frame(minHeight: 44)
            .accessibilityLabel("Audio paused. Resume audio")
            .accessibilityHint(call.muted ? "Your microphone will stay muted." : "Your microphone will resume.")
            .accessibilityIdentifier("voice.resume")
        } else {
            status
        }
        #else
        status
        #endif
    }

    private var status: some View {
        HStack(spacing: 6) {
            if call.state == .connecting || call.state == .ending || call.reconnecting {
                ProgressView().controlSize(.small).accessibilityHidden(true)
            } else {
                Image(systemName: call.muted ? "mic.slash.fill" : "waveform")
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
            }
            ZStack(alignment: .leading) {
                // Reserve the connected label while muted so narrow windows
                // don't move End call between rows after tapping the mic.
                if call.state == .listening {
                    Text(VoiceCallModel.State.listening.rawValue)
                        .hidden()
                        .accessibilityHidden(true)
                }
                Text(label)
                    .accessibilityIdentifier("voice.state")
                    .accessibilityValue(call.muted && call.reconnecting ? "Microphone muted" : "")
            }
            .font(.callout.weight(.medium))
        }
    }
}

struct CallActions: View {
    let call: VoiceCallModel
    var prefix = "voice"

    var body: some View {
        Group {
            Button(call.muted ? "Unmute" : "Mute", systemImage: call.muted ? "mic.fill" : "mic.slash.fill") {
                call.toggleMute()
            }
            .labelStyle(.iconOnly)
            .help(call.muted ? "Unmute" : "Mute")
            .disabled(call.state != .listening)
            .accessibilityIdentifier("\(prefix).mute")
            Button(role: .destructive) { call.end() } label: {
                Label("End call", systemImage: "phone.down.fill")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.white)
                    #if os(macOS)
                    // Inactive window chrome can otherwise turn the red bezel white.
                    .frame(width: 28, height: 28)
                    .background(.red, in: Circle())
                    .contentShape(Circle())
                    #endif
            }
            #if os(macOS)
            .buttonStyle(.plain)
            #else
            .buttonStyle(.borderedProminent)
            .tint(.red)
            #endif
            .help("End call")
            .disabled(!call.active)
            .accessibilityIdentifier("\(prefix).end")
        }
    }
}
