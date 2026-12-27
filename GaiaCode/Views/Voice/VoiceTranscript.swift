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
    @Namespace private var heading
    @Namespace private var tail
    @State private var selected: Selection = .recent
    @State private var pageRequest: PageRequest?

    private enum Selection {
        case recent
        case none
        case containing(String)
    }

    private struct PageRequest: Equatable {
        let id = UUID()
        let earlier: Bool
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if call.loading {
                ProgressView("Loading conversation…")
                    .controlSize(.small)
            }
            if !call.savedRows.isEmpty {
                savedConversation
            }
            if call.busy && call.messages.count > call.liveOffset {
                Label("Current call", systemImage: "phone.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.tint)
                rows(call.messages.dropFirst(call.liveOffset))
            }
        }
        .overlay(alignment: .bottom) { Color.clear.frame(height: 1).id(tail) }
        .task(id: pageRequest) {
            guard let pageRequest, let workspace = speech.workspace else { return }
            await call.browseHistory(using: workspace, earlier: pageRequest.earlier)
            guard !Task.isCancelled else { return }
            self.pageRequest = nil
            pendingAnchor?.wrappedValue = heading
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: call.liveOffset, initial: true) {
            // Keep the compact history row visible above the call controls.
            if call.preparing && call.liveOffset > 0 {
                pendingAnchor?.wrappedValue = tail
            }
        }
        .onChange(of: call.active) {
            if call.active { pendingAnchor?.wrappedValue = tail }
        }
        .onChange(of: call.historyExpanded) {
            if call.historyExpanded {
                pendingAnchor?.wrappedValue = heading
            } else {
                pageRequest = nil
                selected = .recent
            }
        }
        .privacySensitive()
    }

    private var savedConversation: some View {
        let groups = VoiceTranscriptGroup.groups(call.savedRows)
        let single = groups.count == 1 ? groups.first : nil
        let currentID = call.busy && call.liveOffset < call.messages.count
            ? call.messages[call.liveOffset].callId : nil
        let sameCall = currentID != nil && single?.messages.first?.callId == currentID

        return VStack(alignment: .leading, spacing: 8) {
            CallHistoryButton(title: sameCall ? "Earlier in this call" : "Call history", icon: "waveform",
                              detail: stamp(single?.messages.first?.at),
                              expanded: call.historyExpanded) {
                call.historyExpanded.toggle()
            }
            if call.historyExpanded {
                if let single {
                    if call.hasEarlier { pageLink(earlier: true) }
                    rows(single.messages)
                    if call.hasLater { pageLink(earlier: false) }
                } else {
                    if call.hasLater { pageLink(earlier: false) }
                    ForEach(groups.reversed()) { group in
                        let open = isSelected(group, latest: groups.last?.id)
                        let title = stamp(group.messages.first?.at)
                            ?? (group.messages.first?.callId == nil ? "Earlier messages" : "Voice call")
                        let preview = open ? nil : group.messages.first { $0.speaker == "user" }?.text
                        CallHistoryButton(title: title, icon: "phone", preview: preview, expanded: open) {
                            selected = open ? .none : .containing(group.id)
                        }
                        if open { rows(group.messages) }
                    }
                    if call.hasEarlier { pageLink(earlier: true) }
                }
            }
        }
        .overlay(alignment: .top) {
            Color.clear.frame(height: 1).id(heading).allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
    }

    private func isSelected(_ group: VoiceTranscriptGroup, latest: String?) -> Bool {
        switch selected {
        case .recent: group.id == latest
        case .none: false
        case .containing(let id): group.messages.contains { $0.id == id }
        }
    }

    private func pageLink(earlier: Bool) -> some View {
        Button {
            if let id = call.sessionID { speech.stop(for: id) }
            if let edge = earlier ? call.savedRows.first : call.savedRows.last {
                selected = .containing(edge.id)
            }
            pageRequest = PageRequest(earlier: earlier)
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

    private func stamp(_ value: String?) -> String? {
        timestamp(value)?.formatted(date: .abbreviated, time: .shortened)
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

/// Keep the chevron next to the title on an iPad. Move the date below
/// the label at accessibility type sizes.
private struct CallHistoryButton: View {
    let title: String
    let icon: String
    var detail: String?
    var preview: String?
    let expanded: Bool
    let toggle: () -> Void

    @Environment(\.dynamicTypeSize) private var textSize

    private var heading: some View {
        HStack(spacing: 8) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.medium))
            Image(systemName: expanded ? "chevron.down" : "chevron.forward")
                .font(.caption.weight(.semibold))
        }
    }

    var body: some View {
        #if os(iOS)
        let hitHeight: CGFloat = 44
        #else
        let hitHeight: CGFloat = 36
        #endif
        return Button(action: toggle) {
            let layout = textSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 10))
            VStack(alignment: .leading, spacing: 4) {
                layout {
                    heading.layoutPriority(1)
                    if let detail {
                        Text(detail)
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let preview {
                    Text(verbatim: preview)
                        .font(.callout)
                        .foregroundStyle(Color.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 24)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: hitHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .textSelection(.disabled)
        .foregroundStyle(.secondary)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text([detail, preview, expanded ? "Expanded" : "Collapsed"]
            .compactMap { $0 }.joined(separator: ", ")))
    }
}
