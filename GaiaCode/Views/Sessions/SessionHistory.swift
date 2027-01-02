import GaiaCodeReview
import GaiaSDK
import SwiftUI

struct SessionHistory: View {
    let item: CodeSession
    let api: CodeSessionsClient
    let window: ConversationWindow
    let openFile: ((String) -> Void)?
    let canReview: Bool
    let openRelated: ((CodeSession) -> Void)?
    let openChanges: () -> Void
    let openChecks: (() -> Void)?
    let canNavigate: Bool

    var recovery: CodeFailureRecovery?
    var showsControls = false
    var insert: ((String) -> Void)?
    var compose: ((CodeTurnView.DraftAction) -> Void)?
    @Environment(\.codeSpeech) private var speech

    private var call: VoiceCallModel? {
        guard let call = speech?.call, call.sessionID == item.id else { return nil }
        return call
    }

    private struct Revision: Equatable {
        let version: Int
        let voiceCount: Int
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
        }
    }

    var body: some View {
        let page = window.visible(in: item)
        let latest = page.end == item.turnCount
        let revision = Revision(version: item.version, voiceCount: call?.messages.count ?? 0,
                                callBusy: call?.busy == true)
        ReadingTimeline(revision: revision, keepPositionOnResize: true, jump: window.jump,
                        atLatestPage: latest, loadEdge: { if window.failure == nil { load($0) } },
                        resumeLatest: window.latest) {
            timelineRows(page, latest: latest)
                .frame(maxWidth: 780, alignment: .leading)
                .textSelection(.enabled)
                .padding()
                .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .top, spacing: 0) { pageStatus }
        .overlay(alignment: window.loading == .older ? .top : .bottom) {
            if window.loading != nil {
                ProgressView("Loading messages…")
                    .labelsHidden()
                    .controlSize(.small)
                    .padding(8)
                    .background(.regularMaterial, in: Circle())
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .onDisappear {
            window.cancel()
            speech?.stop(for: item.id)
        }
        .onChange(of: page.start..<page.end) { _, turns in
            speech?.stopEvictedAnswer(for: item.id, visibleTurns: turns)
        }
        .onChange(of: call?.preparing) {
            if call?.preparing == true { window.latest() }
        }
    }

    private func timelineRows(_ page: ConversationWindow.Slice, latest: Bool) -> some View {
        let turns = page.turns
        let count = max(0, turns.count - (latest ? 1 : 0))
        return VStack(alignment: .leading, spacing: 20) {
            if count > 0 {
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(page.start..<(page.start + count), id: \.self) { index in
                        let turn = turns[index - page.start]
                        VStack(alignment: .leading, spacing: 12) {
                            CodeTurnView(turn: turn, api: api, sessionID: item.id,
                                         latest: false, reader: reader(index), openFile: openFile)
                                .draftActions(compose)
                                .codeReplyLinks(for: item)
                            guidance(turn.steering)
                        }
                        .id(index)
                    }
                }
            }
            if latest {
                latestRows(page)
                if let recovery { recovery }
                if canReview {
                    RelatedRepositories(parent: item, api: api, canNavigate: canNavigate,
                                        open: openRelated, changes: openChanges, checks: openChecks)
                        .id(item.id)
                }
            }
        }
    }

    @ViewBuilder private func guidance(_ entries: [CodeSession.Guidance]?) -> some View {
        ForEach(entries ?? []) { entry in
            VStack(alignment: .leading, spacing: 4) {
                let status = guidanceStatus(entry.status)
                if entry.status == "undelivered", let compose {
                    let reuse = Button {
                        compose(.reusePrompt(entry.prompt))
                    } label: {
                        Text("Reuse prompt")
                            .frame(minHeight: hitSize)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityHint("Add this guidance to the draft without sending it.")
                    .accessibilityIdentifier("turn.guidance.reuse")

                    ViewThatFits(in: .horizontal) {
                        HStack {
                            status
                            Spacer(minLength: 8)
                            reuse
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            status
                            reuse
                        }
                    }
                } else {
                    status.frame(maxWidth: .infinity, alignment: .leading)
                }
                Text(verbatim: entry.prompt).textSelection(.enabled)
            }
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private func guidanceStatus(_ status: String) -> some View {
        Group {
            switch status {
            case "pending": Label("Sending guidance", systemImage: "clock")
            case "applied": Label("Guidance delivered", systemImage: "checkmark.circle")
            case "undelivered": Label("Not delivered", systemImage: "exclamationmark.circle")
            default: Label("Guidance", systemImage: "location.north")
            }
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.secondary)
        .accessibilityIdentifier("turn.guidance." + status)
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

    static func repeatsMessage(_ message: String, in item: CodeSession, latest: CodeSession.Turn?) -> Bool {
        guard let summary = latest?.summary else { return false }
        if message == summary { return true }
        // Publication reports append verified PR links after the server's status paragraph.
        // Preserve later status changes and errors even if the same words appear in the answer.
        guard item.state == "review",
              let footer = summary.range(of: "\n\n- [", options: .backwards) else { return false }
        let report = summary[..<footer.lowerBound]
        guard report == message || report.hasSuffix("\n\n" + message) else { return false }
        let links = [item.githubPullRequestURL] + (item.relatedTasks ?? []).map(\.githubPullRequestURL)
        let endings = links.compactMap { $0 }.map { "](\($0.absoluteString))" }
        return summary[footer.lowerBound...].split(separator: "\n").allSatisfy { line in
            line.hasPrefix("- [") && endings.contains(where: { line.hasSuffix($0) })
        }
    }

    @ViewBuilder private func latestRows(_ page: ConversationWindow.Slice) -> some View {
        // Keep the live turn eagerly measured. Late diffs should
        // not move the disclosure behind the navigation bar.
        if let current = page.turns.last {
            CodeTurnView(turn: current, api: api, sessionID: item.id,
                         reader: reader(page.end - 1), openFile: openFile)
                .draftActions(allowQuote: !item.isActive, compose)
                .codeReplyLinks(for: item)
                .id(page.end - 1)
        }
        guidance(item.steering ?? page.turns.last?.steering)
        if let message = item.message, !message.isEmpty, !Self.repeatsMessage(message, in: item, latest: page.turns.last),
           !(CodeTurnView.isStopNotice(message) && (page.turns.last?.activity?.status == "stopped"
               || CodeTurnView.isStopNotice(page.turns.last?.summary))),
           !item.isActive || page.turns.last?.activity == nil {
            CodeMessage(message).codeReplyLinks(for: item)
        } else if page.turns.isEmpty && !item.isActive {
            Text("No messages yet.").foregroundStyle(.secondary)
        }
        if item.state != "review", !showsControls || !item.isActive,
           !Self.showsOutcome(item, latest: page.turns.last) {
            CodeState(item: item).accessibilityIdentifier("history.sessionStatus")
        }
        if api.isPaired, canReview, let captures = item.debugEvidence, !captures.isEmpty {
            BrowserEvidence(captures: captures).id(item.id)
        }
        if let call, let speech, !call.messages.isEmpty || (call.preparing && call.loading) {
            VoiceTranscript(call: call, speech: speech, insert: insert)
        }
    }
}
