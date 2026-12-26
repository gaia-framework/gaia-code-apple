import GaiaCodeReview
import GaiaSDK
import SwiftUI

struct SessionHistory: View {
    let item: CodeSession
    let api: CodeSessionsClient
    let openFile: ((String) -> Void)?

    var showsControls = false
    var insert: ((String) -> Void)?
    @Environment(\.codeSpeech) private var speech

    @State private var window = ConversationWindow()

    private var call: VoiceCallModel? {
        guard let call = speech?.call, call.sessionID == item.id else { return nil }
        return call
    }

    private struct Revision: Equatable {
        let version: Int
        let voiceCount: Int
        let expanded: Bool
        let callBusy: Bool
    }

    private func reader(_ index: Int) -> CodeAnswerReader? {
        guard let speech, speech.readingChoice != nil, speech.call?.busy != true else { return nil }
        let source = CodeSpeechSettings.Playback.answer(item.id, index)
        return CodeAnswerReader(reading: speech.playback == source) { speech.toggle(source) }
    }

    private func load(_ direction: ConversationWindow.Direction) {
        Task {
            await window.move(direction, in: item) { before, start in
                try await api.history(id: item.id, before: before, start: start)
            }
        }
    }

    private func navigation(_ direction: ConversationWindow.Direction, page: ConversationWindow.Slice) -> some View {
        let older = direction == .older
        return VStack(spacing: 6) {
            HStack {
                Button(older ? "Earlier messages" : "Newer messages", systemImage: older ? "arrow.up" : "arrow.down") {
                    load(direction)
                }
                .accessibilityIdentifier(older ? "history.older" : "history.newer")
                if window.loading == direction { ProgressView().controlSize(.small) }
                Spacer()
                if older && page.start > 40 {
                    Button("First message") { load(.beginning) }
                        .accessibilityIdentifier("history.header.first")
                }
            }
            .disabled(window.loading != nil)
            if let failure = window.failure {
                Text(failure).foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .buttonStyle(.borderless)
        .padding(.vertical, 6)
    }

    var body: some View {
        let page = window.visible(in: item)
        let latest = page.end == item.turnCount
        let revision = Revision(version: latest ? item.version : -1, voiceCount: call?.messages.count ?? 0,
                                expanded: call?.historyExpanded ?? false, callBusy: call?.busy == true)
        let firstAction: (() -> Void)? = page.start > 0 ? { load(.beginning) } : nil
        let latestAction: (() -> Void)? = latest ? nil : { window.latest() }
        ReadingTimeline(revision: revision, keepPositionOnResize: true, jump: window.jump,
                        loadEdge: { load($0) }, jumpToFirst: firstAction, returnToLatest: latestAction) {
            timelineRows(page, latest: latest)
                .frame(maxWidth: 780, alignment: .leading)
                .textSelection(.enabled)
                .padding()
                .frame(maxWidth: .infinity)
        }
        .onDisappear {
            window.cancel()
            speech?.stop(for: item.id)
        }
        .onChange(of: call?.preparing) {
            if call?.preparing == true { window.latest() }
        }
    }

    private func timelineRows(_ page: ConversationWindow.Slice, latest: Bool) -> some View {
        let turns = page.turns
        let count = max(0, turns.count - (latest ? 1 : 0))
        return VStack(alignment: .leading, spacing: 20) {
            if page.start > 0 { navigation(.older, page: page) }
            if count > 0 {
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(page.start..<(page.start + count), id: \.self) { index in
                        CodeTurnView(turn: turns[index - page.start], api: api, sessionID: item.id,
                                     latest: false, reader: reader(index), openFile: openFile)
                            .id(index)
                    }
                }
            }
            if latest {
                latestRows(page)
            } else {
                navigation(.newer, page: page)
            }
        }
    }

    @ViewBuilder private func latestRows(_ page: ConversationWindow.Slice) -> some View {
        // Keep the live turn eagerly measured. Late diffs should
        // not move the disclosure behind the navigation bar.
        if let current = page.turns.last {
            CodeTurnView(turn: current, api: api, sessionID: item.id,
                         reader: reader(page.end - 1), openFile: openFile)
                .id(page.end - 1)
        }
        if let message = item.message, !message.isEmpty, message != page.turns.last?.summary,
           !item.isActive || page.turns.last?.activity == nil {
            CodeMessage(message)
        } else if page.turns.isEmpty && !item.isActive {
            Text("No messages yet.").foregroundStyle(.secondary)
        }
        // A terminal activity already names the outcome and elapsed time.
        let outcomeShown = (item.state == "stopped" || item.state == "failed")
            && page.turns.last?.activity?.status == item.state
        if !outcomeShown && (!showsControls || !item.isActive) { CodeState(item: item) }
        if let call, let speech {
            VoiceTranscript(call: call, speech: speech, insert: insert)
        }
    }
}
