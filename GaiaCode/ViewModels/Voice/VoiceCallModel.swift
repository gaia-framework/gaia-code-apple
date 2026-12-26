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
        case ending = "Ending call…"
        case ended = "Call ended"
    }

    private(set) var sessionID: String?
    private(set) var receiptID: String?
    let destination: CodeSpeech.Destination
    private(set) var state = State.idle
    private(set) var messages: [CodeSpeech.Message] = []
    private(set) var liveOffset = 0
    private(set) var archived: CodeSpeech.HistoryPage?
    private var olderCursor: String?
    var savedRows: ArraySlice<CodeSpeech.Message> {
        if let archived { return archived.messages[...] }
        return messages.prefix(liveOffset)
    }
    var hasEarlier: Bool { archived == nil ? olderCursor != nil : archived?.before != nil }

    var preparing = true
    var historyExpanded = true
    private(set) var muted = false
    private(set) var loading = false
    private(set) var pendingText: String?
    var error: String?
    var draft = ""

    var active: Bool { state == .connecting || state == .listening }
    var busy: Bool { active || state == .ending }
    var prompt: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    var canSend: Bool {
        state == .listening && pendingText == nil && !prompt.isEmpty && prompt.utf16.count <= 4000
    }

    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var stream: CodeCallAudio?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var fetching = UUID()
    @ObservationIgnored private var positions: [String: Int] = [:]
    @ObservationIgnored private var speaking = false

    init(sessionID: String) {
        destination = .existing(sessionID)
        self.sessionID = sessionID
    }

    init(newTask: CodeSpeech.NewTask) {
        destination = .newTask(newTask)
    }

    func history(using client: CodeWorkspaceClient) async {
        guard !active, let sessionID else { return }
        let stamp = UUID()
        fetching = stamp
        loading = true
        defer { if fetching == stamp { loading = false } }
        do {
            let page = try await client.callHistoryPage(sessionID: sessionID)
            let saved = page.messages
            guard !Task.isCancelled, fetching == stamp, !active else { return }
            archived = nil
            olderCursor = page.before
            messages = saved
            liveOffset = saved.count
            positions = Dictionary(uniqueKeysWithValues: saved.enumerated().map { ($0.element.id, $0.offset) })
        } catch {
            guard !Task.isCancelled, fetching == stamp else { return }
            self.error = "Couldn’t load saved calls. " + CodeSpeechSettings.message(error)
        }
    }

    /// Keep only the live tail and one browsed page. Forward navigation
    /// reuses opaque cursor boundaries, never an offset into a changing log.
    func browseHistory(using client: CodeWorkspaceClient, earlier: Bool) async {
        guard !loading, let sessionID else { return }
        let cursor = earlier ? (archived == nil ? olderCursor : archived?.before) : archived?.after
        guard let cursor else { return }
        let stamp = UUID()
        fetching = stamp
        loading = true
        defer { if fetching == stamp { loading = false } }
        do {
            let page = try await client.callHistoryPage(
                sessionID: sessionID, before: earlier ? cursor : nil, after: earlier ? nil : cursor)
            guard !Task.isCancelled, fetching == stamp else { return }
            archived = page.after == nil ? nil : page
        } catch {
            guard !Task.isCancelled, fetching == stamp else { return }
            self.error = "Couldn’t load this part of the call history. " + CodeSpeechSettings.message(error)
        }
    }

    func toggleMute() {
        guard state == .listening else { return }
        muted.toggle()
        stream?.input.listen(!muted)
    }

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
        fetching = UUID()
        loading = false
        error = nil
        archived = nil
        liveOffset = messages.count
        historyExpanded = false
        preparing = false
        state = .connecting
        muted = false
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
                    try await device.start { [weak self] in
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
            if active && !Task.isCancelled { self.error = CodeSpeechSettings.message(error) }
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
            if !closed && error == nil {
                error = "The microphone is off. Couldn’t confirm that the server closed the call."
            }
        }
    }

    private func streamEvents(client: CodeWorkspaceClient, id: String, device: CodeCallAudio, simulated: Bool) async throws {
        var sequence = 0
        while active {
            try Task.checkCancellation()
            let started = ContinuousClock.now
            let text = pendingText
            let pcm = text == nil && !muted ? try device.input.packet() : nil
            let reply = try await exchange(client, id: id, sequence: sequence, pcm: pcm, text: text)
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
                    error = NetworkError.readableServerMessage(reason) ?? "The voice service stopped responding."
                    return
                case .unknown:
                    break
                }
            }
            if reply.closed { return }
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
        if let at = message.at {
            while insertion > liveOffset {
                let previous = messages[insertion - 1]
                guard previous.callId == message.callId, let timestamp = previous.at, timestamp > at else { break }
                insertion -= 1
            }
        }
        messages.insert(message, at: insertion)
        for index in insertion..<messages.endIndex {
            positions[messages[index].id] = index
        }
    }

    private func exchange(
        _ client: CodeWorkspaceClient, id: String, sequence: Int, pcm: Data?, text: String?
    ) async throws -> CodeSpeech.Exchange {
        do {
            return try await client.exchangeVoice(id: id, sequence: sequence, pcm: pcm, text: text)
        } catch let error as URLError where [.networkConnectionLost, .timedOut].contains(error.code) {
            try Task.checkCancellation()
            guard active, !muted || pcm == nil else { throw error }
            return try await client.exchangeVoice(id: id, sequence: sequence, pcm: pcm, text: text)
        }
    }
}
