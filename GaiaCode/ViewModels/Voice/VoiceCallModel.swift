import Foundation
import GaiaSDK
import Observation

/// A new task can be assigned once. Never switch a call to a different checkout.
@MainActor
@Observable
final class VoiceCallModel {
    enum State: String {
        case idle = "Ready to call"
        case connecting = "Connecting…"
        case listening = "Connected"
        case finishing = "Finishing reply…"
        case ending = "Ending call…"
        case ended = "Call ended"
    }

    private(set) var sessionID: String?
    private(set) var receiptID: String?
    let destination: CodeSpeech.Destination
    private(set) var state = State.idle
    private(set) var messages: [CodeSpeech.Message] = []
    private(set) var liveOffset = 0
    private var archived: VoiceHistoryWindow?
    private var olderCursor: String?

    var savedRows: ArraySlice<CodeSpeech.Message> {
        if let archived {
            // A newer archive page can reach the live tail of the same call.
            // Keep that overlap out of the archive while it is already on screen.
            if liveOffset < messages.count {
                let firstLive = messages[liveOffset].id
                return archived.messages.prefix { $0.id != firstLive }
            }
            return archived.messages[...]
        }
        return state == .ended ? messages[...] : messages.prefix(liveOffset)
    }

    var hasLater: Bool {
        guard archived?.after != nil else { return false }
        return liveOffset == 0 || savedRows.last?.id != messages[liveOffset - 1].id
    }

    var hasEarlier: Bool { archived == nil ? olderCursor != nil : archived?.before != nil }

    var preparing: Bool
    var historyExpanded = false {
        didSet {
            if !historyExpanded { archived = nil }
        }
    }
    private(set) var muted = false
    private(set) var audioPaused = false
    private(set) var reconnecting = false
    private(set) var loading = false
    private(set) var pendingText: String?
    var error: String?
    var draft = ""

    var active: Bool { state == .connecting || state == .listening || state == .finishing }
    var busy: Bool { active || state == .ending }
    var prompt: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    var canSend: Bool {
        state == .listening && pendingText == nil && !prompt.isEmpty && prompt.utf16.count <= 4000
    }

    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var archiveRefresh: Task<Void, Never>?
    @ObservationIgnored private var stream: CodeCallAudio?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var fetching = UUID()
    @ObservationIgnored private var loadedHistory = false
    @ObservationIgnored private var positions: [String: Int] = [:]
    @ObservationIgnored private var speaking = false

    init(sessionID: String, preparing: Bool = true) {
        destination = .existing(sessionID)
        self.sessionID = sessionID
        self.preparing = preparing
    }

    init(newTask: CodeSpeech.NewTask) {
        destination = .newTask(newTask)
        preparing = true
    }

    deinit {
        archiveRefresh?.cancel()
    }

    func history(using client: CodeWorkspaceClient) async {
        // An in-flight preload also serves a tap on the headphones. Never
        // overwrite an ended call with a stale saved page when reopening.
        guard let sessionID, state == .idle, !loading, !loadedHistory,
              !Task.isCancelled else { return }
        let stamp = UUID()
        fetching = stamp
        loading = true
        defer { if fetching == stamp { loading = false } }
        do {
            let page = try await client.callHistoryPage(sessionID: sessionID)
            let saved = page.messages
            guard !Task.isCancelled, fetching == stamp, !active else { return }
            loadedHistory = true
            archived = nil
            olderCursor = page.before
            messages = saved
            liveOffset = saved.count
            positions = Dictionary(uniqueKeysWithValues: saved.enumerated().map { ($0.element.id, $0.offset) })
        } catch {
            guard !Task.isCancelled, fetching == stamp, preparing else { return }
            self.error = "Couldn’t load saved calls. " + CodeSpeechSettings.message(error)
        }
    }

    /// Browse by message ID, not by an offset into a changing log. The
    /// currently selected archive page never replaces live call messages.
    func browseHistory(using client: CodeWorkspaceClient, earlier: Bool) async {
        guard !loading, historyExpanded, let sessionID else { return }
        let current = archived ?? VoiceHistoryWindow(messages: Array(savedRows), before: olderCursor)
        guard let cursor = earlier ? current.before : current.after else { return }
        let stamp = UUID()
        fetching = stamp
        loading = true
        defer { if fetching == stamp { loading = false } }
        do {
            let page = try await client.callHistoryPage(
                sessionID: sessionID, before: earlier ? cursor : nil, after: earlier ? nil : cursor)
            guard !Task.isCancelled, fetching == stamp, historyExpanded else { return }
            archived = try VoiceHistoryWindow(extending: current, with: page, earlier: earlier)
        } catch {
            guard !Task.isCancelled, fetching == stamp, historyExpanded else { return }
            self.error = "Couldn’t load this part of the call history. " + CodeSpeechSettings.message(error)
        }
    }

    func toggleMute() {
        guard state == .listening else { return }
        muted.toggle()
        stream?.input.listen(!muted)
    }

    #if os(iOS)
    func resumeAudio() {
        guard audioPaused, state == .listening else { return }
        stream?.resumeAudio()
    }
    #endif

    func enqueue() {
        guard canSend else { return }
        pendingText = prompt
    }

    func end() {
        guard active else { return }
        state = .ending
        stream?.stop()
        stream = nil
        // Do not cancel an outstanding start. If its reply arrives after dismissal
        // we still need its call ID to release the server-side session.
        // A new session's ID can arrive in the last in-flight exchange. Let
        // that receipt settle after capture stops, without another poll.
        if speaking, sessionID != nil { worker?.cancel() }
    }

    func start(
        using client: CodeWorkspaceClient,
        choice: CodeSpeech.Choice,
        after playback: Task<Void, Never>? = nil
    ) {
        guard !active, worker == nil else { return }
        archiveRefresh?.cancel()
        fetching = UUID()
        loading = false
        error = nil
        positions = Dictionary(uniqueKeysWithValues: messages.enumerated().map { ($0.element.id, $0.offset) })
        liveOffset = messages.count
        historyExpanded = false
        preparing = false
        state = .connecting
        muted = false
        audioPaused = false
        let epoch = UUID()
        generation = epoch
        let device = CodeCallAudio()
        stream = device
        worker = Task { [weak self] in
            // An interrupted clip deactivates the shared iOS audio session.
            // Wait for it to finish before opening the microphone.
            await playback?.value
            await self?.run(client: client, choice: choice, device: device, epoch: epoch)
        }
    }

    private func run(client: CodeWorkspaceClient, choice: CodeSpeech.Choice, device: CodeCallAudio, epoch: UUID) async {
        var callID: String?
        defer {
            stream = nil
            pendingText = nil
            speaking = false
            audioPaused = false
            historyExpanded = false
            liveOffset = messages.count
            state = .ended
            worker = nil
        }
        do {
            #if DEBUG
            let simulated = CommandLine.arguments.contains("--ui-test-documents") && client.apiRoot.contains("documents.invalid/")
            #else
            let simulated = false
            #endif
            if !simulated {
                guard active, await CodeCallAudio.permission() else { throw CallAudioError.denied }
            }
            guard active else { return }
            let target = sessionID.map(CodeSpeech.Destination.existing) ?? destination
            let id = try await client.startCall(destination: target, choice: choice)
            callID = id
            if active {
                speaking = true
                if !simulated {
                    try await device.start(onPause: { [weak self] paused in
                        Task { @MainActor in
                            guard let self, self.generation == epoch, self.active else { return }
                            self.audioPaused = paused
                        }
                    }) { [weak self] in
                        Task { @MainActor in
                            guard let self, self.generation == epoch, self.active else { return }
                            self.error = CallAudioError.interrupted.localizedDescription
                            self.end()
                        }
                    }
                }
                try await streamEvents(client: client, id: id, device: device, simulated: simulated)
            }
        } catch {
            if active && !Task.isCancelled {
                self.error = CodeSpeechSettings.message(error)
                // A failed poll can arrive while the previous reply is still
                // audible. Stop capture immediately and keep End Call available.
                if speaking, device.input.active, VoiceFrameDelivery.shouldFinishPlayback(after: error) {
                    state = .finishing
                    await device.finishPlayback()
                }
            }
        }
        device.stop()
        state = .ending
        if let callID {
            // Cleanup must survive cancellation of the long-poll task.
            let closed = await Task {
                do {
                    try await client.stopCall(id: callID)
                    return true
                } catch { return false }
            }.value
            if closed { refreshSavedTail(using: client, epoch: epoch) }
            if !closed && error == nil {
                error = "The microphone is off. Couldn’t confirm that the server closed the call."
            }
        }
    }

    /// The provider can finalize a caption or recording during hangup, after
    /// the last exchange. Fetch it without holding up dismissal or redial.
    private func refreshSavedTail(using client: CodeWorkspaceClient, epoch: UUID) {
        guard let sessionID else { return }
        archiveRefresh = Task { [weak self] in
            guard !Task.isCancelled, let page = try? await client.callHistoryPage(sessionID: sessionID),
                  !Task.isCancelled, let self, self.generation == epoch, self.state == .ended else { return }
            self.reconcileSavedTail(page)
        }
    }

    func reconcileSavedTail(_ page: CodeSpeech.HistoryPage) {
        guard !page.messages.isEmpty else { return }
        // Rows before the new boundary are still reachable by cursor. Keep
        // the current view if someone opened history while the request ran.
        let start = page.before.map { positions[$0] ?? messages.endIndex } ?? 0
        if historyExpanded, archived == nil, start > 0 {
            archived = VoiceHistoryWindow(messages: messages, before: olderCursor, after: messages.last?.id)
        }

        // Prefer the archive's order and recording metadata. Some hosts can
        // still be catching up, so retain live rows missing within this page.
        let saved = Set(page.messages.map(\.id))
        let pending = messages[start...].filter { !saved.contains($0.id) }
        messages = page.messages
        olderCursor = page.before
        positions = Dictionary(uniqueKeysWithValues: messages.enumerated().map { ($0.element.id, $0.offset) })
        liveOffset = 0
        for message in pending { receive(message) }
        liveOffset = messages.count
    }

    private func streamEvents(client: CodeWorkspaceClient, id: String, device: CodeCallAudio, simulated: Bool) async throws {
        var sequence = 0
        while active {
            try Task.checkCancellation()
            let started = ContinuousClock.now
            let text = pendingText
            let reply = try await exchange(client, id: id, sequence: sequence, input: device.input, text: text)

            if let assigned = reply.sessionId {
                guard !assigned.isEmpty, sessionID == nil || sessionID == assigned else {
                    throw NetworkError.invalidResponse
                }
                if sessionID == nil { sessionID = assigned }
            }
            guard active else { return }
            sequence += 1
            if let text {
                if text == prompt { draft = "" }
                pendingText = nil
            }
            if reply.ready && state == .connecting {
                state = .listening
                device.input.listen(!muted)
            }

            var terminalError: String?
            for event in reply.events {
                guard active else { return }
                switch event {
                case .audio(let pcm):
                    if !simulated { try await device.play(pcm) }
                case .interrupted:
                    device.interrupt()
                case .transcript(let message):
                    if VoiceTranscriptRow(message).receipt { receiptID = message.id }
                    receive(message)
                case .error(let reason):
                    terminalError = NetworkError.readableServerMessage(reason) ?? "The voice service stopped responding."
                case .unknown:
                    break
                }
            }

            if reply.sessionId != nil { compactSavedMessages() }

            if reply.closed || terminalError != nil {
                guard active else { return }
                if !simulated {
                    state = .finishing
                    await device.finishPlayback()
                }
                if active { error = terminalError }
                return
            }

            try await Task.sleep(until: started.advanced(by: .milliseconds(180)), clock: .continuous)
        }
    }

    /// Speech recognition can deliver an earlier utterance after the answer.
    /// Keep new rows in server timestamp order inside this call. Equal times
    /// retain arrival order. A repeated message updates only its existing row.
    func receive(_ message: CodeSpeech.Message) {
        if let index = positions[message.id] {
            messages[index] = message
            return
        }
        var insertion = messages.endIndex
        if let at = VoiceTimestamp.date(message.at) {
            while insertion > liveOffset {
                let previous = messages[insertion - 1]
                guard previous.callId == message.callId,
                      let timestamp = VoiceTimestamp.date(previous.at), timestamp > at else { break }
                insertion -= 1
            }
        }
        messages.insert(message, at: insertion)
        for index in insertion..<messages.endIndex {
            positions[messages[index].id] = index
        }
    }

    /// The exchange acknowledges a task only after persisting its transcript.
    /// Roll by a full page, so frequent arrivals do not constantly move the
    /// boundary or rebuild the ID index. Earlier messages stay accessible by ID.
    func compactSavedMessages() {
        let page = VoiceHistoryWindow.pageSize
        guard sessionID != nil, messages.count > 3 * page else { return }

        if historyExpanded, archived == nil, liveOffset > 0 {
            let saved = Array(messages.prefix(liveOffset))
            archived = VoiceHistoryWindow(messages: saved, before: olderCursor, after: saved.last?.id)
        }

        let liveCount = min(page, messages.count - liveOffset)
        messages = Array(messages.suffix(2 * page))
        olderCursor = messages.first?.id
        liveOffset = messages.count - liveCount
        positions = Dictionary(uniqueKeysWithValues: messages.enumerated().map { ($0.element.id, $0.offset) })
    }

    private func exchange(
        _ client: CodeWorkspaceClient, id: String, sequence: Int, input: VoiceInput, text: String?
    ) async throws -> CodeSpeech.Exchange {
        let frame = try VoiceFrameDelivery(input: input, text: text, muted: muted)
        defer { if reconnecting { reconnecting = false } }

        return try await frame.deliver { frame in
            try await client.exchangeVoice(id: id, sequence: sequence, pcm: frame.pcm, text: frame.text,
                                           deadline: frame.attemptDeadline()) {
                try frame.beforeUpload()
            }
        } retry: { delay in
            guard active else { throw CancellationError() }
            reconnecting = true
            try await Task.sleep(for: delay)
        }
    }
}
