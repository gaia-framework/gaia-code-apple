import GaiaCodeReview
import GaiaSDK
import SwiftUI

/// Shares the existing Activity scroll view so receiving speech never
/// covers a question, approval or expanded diff.
struct VoiceTranscript: View {
    @Bindable var call: VoiceCallModel
    let speech: CodeSpeechSettings
    var insert: ((String) -> Void)?
    @Environment(\.pendingCodeActivityAnchor) private var pendingAnchor
    @Namespace private var tail

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if call.loading {
                ProgressView("Loading conversation…")
                    .controlSize(.small)
            }
            if call.liveOffset > 0 {
                DisclosureGroup(isExpanded: $call.historyExpanded) {
                    if call.historyExpanded {
                        history(call.messages.prefix(call.liveOffset))
                            .padding(.top, 10)
                    }
                } label: {
                    Label("Call history", systemImage: "waveform")
                        .font(.subheadline.weight(.medium))
                }
            }
            if call.messages.count > call.liveOffset {
                if call.busy {
                    rows(call.messages.dropFirst(call.liveOffset))
                } else {
                    RecentCall(call: call) {
                        rows(call.messages.dropFirst(call.liveOffset))
                    }
                }
            }
            Color.clear.frame(height: 1).id(tail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: call.loading, initial: true) {
            // Opening controls shrinks the visible timeline. Show the most
            // recent recording as soon as the saved transcript arrives.
            if call.preparing && !call.loading && call.liveOffset > 0 {
                pendingAnchor?.wrappedValue = tail
            }
        }
        .onChange(of: call.active) {
            if call.active { pendingAnchor?.wrappedValue = tail }
        }
        .onChange(of: call.historyExpanded) {
            // A phone may only have room for the disclosure above the
            // composer. Reveal the saved rows when opening it again.
            if call.historyExpanded && !call.busy { pendingAnchor?.wrappedValue = tail }
        }
        .privacySensitive()
    }

    @ViewBuilder
    private func history(_ messages: ArraySlice<CodeSpeech.Message>) -> some View {
        let groups = VoiceTranscriptGroup.groups(messages)
        if groups.count == 1 {
            rows(messages)
        } else {
            ForEach(groups) { group in
                DisclosureGroup {
                    rows(group.messages)
                        .padding(.top, 8)
                } label: {
                    HStack {
                        Text(group.messages.first?.callId == nil ? "Earlier messages" : "Voice call")
                        if let start = timestamp(group.messages.first?.at) {
                            Text(start.formatted(date: .abbreviated, time: .shortened))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.subheadline)
                }
            }
        }
    }

    private func timestamp(_ value: String?) -> Date? {
        guard let value else { return nil }
        return (try? Date(value, strategy: .iso8601)) ??
            (try? Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }

    private func rows(_ messages: ArraySlice<CodeSpeech.Message>) -> some View {
        Group {
            // Small, frequently toggled transcripts should lay out in a
            // single pass. Large calls still virtualize offscreen views.
            if messages.count <= 12 {
                VStack(alignment: .leading, spacing: 14) { entries(messages) }
            } else {
                LazyVStack(alignment: .leading, spacing: 14) { entries(messages) }
            }
        }
        .onDisappear {
            guard case let .clip(sessionID, messageID) = speech.playback,
                  sessionID == call.sessionID, messages.contains(where: { $0.id == messageID }) else { return }
            speech.stop(for: sessionID)
        }
    }

    private func entries(_ messages: ArraySlice<CodeSpeech.Message>) -> some View {
        ForEach(VoiceTranscriptRow.rows(messages)) { row in
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Label(row.receipt ? "Task status" : (row.speaker == "user" ? "You" : "Voice assistant"),
                          systemImage: row.receipt ? "terminal" : (row.speaker == "user" ? "mic" : "waveform"))
                        .font(.caption.weight(.semibold))
                    if let date = timestamp(row.at) {
                        Text(date.formatted(date: .abbreviated, time: .shortened)).font(.caption)
                    }
                }
                .foregroundStyle(.secondary)
                if row.receipt {
                    CodeMessage(row.text)
                } else {
                    Text(verbatim: row.text)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !call.busy {
                    CodeResponseActions(transcript: row.text, recording: recording(for: row),
                                        addToDraft: insert)
                }
            }
        }
    }

    private func recording(for row: VoiceTranscriptRow) -> CodeAnswerReader? {
        guard let clip = row.clipID, let sessionID = call.sessionID else { return nil }
        let source = CodeSpeechSettings.Playback.clip(sessionID, clip)
        return CodeAnswerReader(reading: speech.playback == source) { speech.toggle(source) }
    }
}

private struct RecentCall<Content: View>: View {
    let call: VoiceCallModel
    @ViewBuilder let content: () -> Content
    @State private var expanded = true

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            if expanded { content().padding(.top, 10) }
        } label: {
            Label(call.sessionID == nil ? "Call ended" : "Last voice call", systemImage: "phone.down")
                .font(.subheadline.weight(.medium))
        }
    }
}
