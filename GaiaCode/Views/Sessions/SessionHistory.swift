import GaiaCodeReview
import GaiaSDK
import SwiftUI

struct SessionHistory: View {
    let item: CodeSession
    let api: CodeSessionsClient
    let window: ConversationWindow
    let openFile: ((String) -> Void)?

    var showsControls = false
    var insert: ((String) -> Void)?
    @Environment(\.codeSpeech) private var speech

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

    #if os(iOS)
    private var hitSize: CGFloat { 44 }
    #else
    private var hitSize: CGFloat { 28 }
    #endif

    private func navigation(_ direction: ConversationWindow.Direction, page: ConversationWindow.Slice) -> some View {
        let older = direction == .older
        let label = older ? "Earlier messages" : "Newer messages"
        let boundary = Button { load(direction) } label: {
            HStack {
                Label(label, systemImage: older ? "arrow.up" : "arrow.down")
                if window.loading == direction { ProgressView().controlSize(.small) }
            }
            .frame(minHeight: hitSize)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier(older ? "history.older" : "history.newer")
        let first = Button { load(.beginning) } label: {
            Text("First message").frame(minHeight: hitSize).contentShape(Rectangle())
        }
        .accessibilityIdentifier("history.header.first")

        return Group {
            if older && page.start > 40 {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { boundary; Spacer(minLength: 0); first }
                    VStack(alignment: .leading, spacing: 0) { boundary; first }
                }
            } else {
                boundary
            }
        }
        .font(.callout)
        .buttonStyle(.borderless)
        .disabled(window.loading != nil)
        .textSelection(.disabled)
    }

    @ViewBuilder private var pageStatus: some View {
        if let direction = window.failedDirection, let message = window.failure {
            HStack(spacing: 8) {
                Text(message).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button { load(direction) } label: {
                    Text("Retry").frame(minHeight: hitSize).contentShape(Rectangle())
                }
                .accessibilityIdentifier("history.retry")
                Button { window.dismissFailure() } label: {
                    Label("Dismiss", systemImage: "xmark").labelStyle(.iconOnly)
                        .frame(width: hitSize, height: hitSize).contentShape(Rectangle())
                }
            }
            .font(.callout)
            .buttonStyle(.borderless)
            .padding(.horizontal)
            .background(.bar)
            .onAppear { AccessibilityNotification.Announcement(message).post() }
        } else if window.loading == .beginning {
            ProgressView("Loading first message…").controlSize(.small)
                .frame(maxWidth: .infinity).padding(8).background(.bar)
        }
    }

    var body: some View {
        let page = window.visible(in: item)
        let latest = page.end == item.turnCount
        let revision = Revision(version: latest ? item.version : -1, voiceCount: call?.messages.count ?? 0,
                                expanded: call?.historyExpanded ?? false, callBusy: call?.busy == true)
        let firstAction: (() -> Void)? = page.start > 0 && window.loading == nil ? { load(.beginning) } : nil
        let latestAction: (() -> Void)? = latest ? nil : { window.latest() }
        ReadingTimeline(revision: revision, keepPositionOnResize: true, jump: window.jump,
                        loadEdge: { if window.failure == nil { load($0) } },
                        jumpToFirst: firstAction, returnToLatest: latestAction) {
            timelineRows(page, latest: latest)
                .frame(maxWidth: 780, alignment: .leading)
                .textSelection(.enabled)
                .padding()
                .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .top, spacing: 0) { pageStatus }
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

    static func showsOutcome(_ item: CodeSession, latest: CodeSession.Turn?) -> Bool {
        switch item.state {
        case "stopped":
            return latest?.activity?.status == "stopped"
                || CodeTurnView.isStopNotice(latest?.summary) || CodeTurnView.isStopNotice(item.message)
        case "failed":
            // CodeState may carry a pending action instead of the failure.
            return item.approval == nil && item.question == nil && item.compaction?.state != "compacting"
                && latest?.activity?.status == "failed"
        default:
            return false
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
           !(CodeTurnView.isStopNotice(message) && (page.turns.last?.activity?.status == "stopped"
               || CodeTurnView.isStopNotice(page.turns.last?.summary))),
           !item.isActive || page.turns.last?.activity == nil {
            CodeMessage(message)
        } else if page.turns.isEmpty && !item.isActive {
            Text("No messages yet.").foregroundStyle(.secondary)
        }
        if (!showsControls || !item.isActive) && !Self.showsOutcome(item, latest: page.turns.last) {
            CodeState(item: item).accessibilityIdentifier("history.sessionStatus")
        }
        if let call, let speech {
            VoiceTranscript(call: call, speech: speech, insert: insert)
        }
    }
}
