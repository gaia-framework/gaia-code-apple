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
    @Namespace private var historyHeader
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
                        if call.hasEarlier {
                            pageLink(earlier: true)
                        }
                        history(call.savedRows)
                        if call.archived != nil {
                            pageLink(earlier: false)
                        }
                    }
                } label: {
                    Label("Call history", systemImage: "waveform")
                        .font(.subheadline.weight(.medium))
                        .id(historyHeader)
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
        .disclosureGroupStyle(TranscriptDisclosureStyle())
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: call.liveOffset, initial: true) {
            // Opening controls shrinks the visible timeline. Show the most
            // recent recording as soon as the saved transcript arrives.
            if call.preparing && call.liveOffset > 0 {
                pendingAnchor?.wrappedValue = tail
            }
        }
        .onChange(of: call.active) {
            if call.active { pendingAnchor?.wrappedValue = tail }
        }
        .onChange(of: call.historyExpanded) {
            // An expanded recent call can be several screens below the saved
            // history. Keep the disclosure and its first rows together.
            if call.historyExpanded && !call.busy { pendingAnchor?.wrappedValue = historyHeader }
        }
        .privacySensitive()
    }

    private func pageLink(earlier: Bool) -> some View {
        Button {
            guard let workspace = speech.workspace else { return }
            if let id = call.sessionID { speech.stop(for: id) }
            Task { await call.browseHistory(using: workspace, earlier: earlier) }
        } label: {
            Label(earlier ? "Earlier voice messages" : "Newer voice messages",
                  systemImage: earlier ? "arrow.up" : "arrow.down")
                .multilineTextAlignment(.leading)
                #if os(iOS)
                .frame(minHeight: 44)
                #endif
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier(earlier ? "voice.history.earlier" : "voice.history.newer")
        .disabled(call.loading || speech.workspace == nil)
        .buttonStyle(.borderless)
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
                } label: {
                    metadata(at: group.messages.first?.at) {
                        Text(group.messages.first?.callId == nil ? "Earlier messages" : "Voice call")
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

    private func metadata<Title: View>(at time: String?, alignment: HorizontalAlignment = .leading,
                                       @ViewBuilder title: () -> Title) -> some View {
        let date = timestamp(time).map { Text($0.formatted(date: .abbreviated, time: .shortened)) }
        let label = title()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { label; date }.fixedSize()
            VStack(alignment: alignment, spacing: 2) { label; date }
        }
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
        .frame(maxWidth: .infinity, alignment: .leading)
        .onDisappear {
            guard case let .clip(sessionID, messageID) = speech.playback,
                  sessionID == call.sessionID, messages.contains(where: { $0.id == messageID }) else { return }
            speech.stop(for: sessionID)
        }
    }

    private func entries(_ messages: ArraySlice<CodeSpeech.Message>) -> some View {
        ForEach(VoiceTranscriptRow.rows(messages)) { row in
            let outgoing = row.speaker == "user"
            VStack(alignment: outgoing ? .trailing : .leading, spacing: 5) {
                metadata(at: row.at, alignment: outgoing ? .trailing : .leading) {
                    Label(row.receipt ? "Task status" : (row.speaker == "user" ? "You" : "Voice assistant"),
                          systemImage: row.receipt ? "terminal" : (row.speaker == "user" ? "mic" : "waveform"))
                        .fontWeight(.semibold)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                if outgoing {
                    CodeUserMessage(question: row.text)
                } else if row.receipt {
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
            .frame(maxWidth: .infinity, alignment: outgoing ? .trailing : .leading)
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
            if expanded { content() }
        } label: {
            Label(call.sessionID == nil ? "Call ended" : "Last voice call", systemImage: "phone.down")
                .font(.subheadline.weight(.medium))
        }
    }
}

/// System disclosure content can center narrow rows on a wide iPad.
/// Keep call titles, speaker lines and text on the Activity leading edge.
private struct TranscriptDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                configuration.isExpanded.toggle()
            } label: {
                HStack(spacing: 8) {
                    configuration.label
                    Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.forward")
                        .font(.caption.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .multilineTextAlignment(.leading)
                #if os(iOS)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                #else
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                #endif
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")
            if configuration.isExpanded {
                configuration.content
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
