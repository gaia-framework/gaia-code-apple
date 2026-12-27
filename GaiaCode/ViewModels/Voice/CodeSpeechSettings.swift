import CryptoKit
import GaiaSDK
import SwiftUI

enum CodeTheme: String, Codable, CaseIterable {
    case system, light, dark
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

struct SpeechPreferences: Codable, Equatable {
    var theme = CodeTheme.system
    var read: CodeSpeech.Choice?
    var call: CodeSpeech.Choice?

    mutating func reconcile(_ catalog: CodeSpeech.Catalog) {
        read = SpeechOptions(catalog.tts).resolved(read)
        call = SpeechOptions(catalog.calls).resolved(call)
    }

    static func key(server: String, scope: String?) -> String? {
        guard let scope, !scope.isEmpty else { return nil }
        let digest = SHA256.hash(data: Data((server + "\n" + scope).utf8))
        return "code.speech." + Data(digest).base64EncodedString()
    }
}

@MainActor
@Observable
final class CodeSpeechSettings {
    enum Playback: Hashable {
        case answer(String, Int)
        case clip(String, String)

        var sessionID: String {
            switch self {
            case .answer(let id, _), .clip(let id, _): id
            }
        }
    }

    private(set) var catalog: CodeSpeech.Catalog?
    private(set) var server = ""
    private(set) var workspace: CodeWorkspaceClient?
    private(set) var loading = false
    private(set) var status: String?
    private(set) var playback: Playback?
    var call: VoiceCallModel?
    var playbackError: String?
    var preferences = SpeechPreferences() {
        didSet {
            if let key, let data = try? JSONEncoder().encode(preferences) {
                defaults.set(data, forKey: key)
            }
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var key: String?
    @ObservationIgnored private var epoch = UUID()
    @ObservationIgnored private var playID = UUID()
    @ObservationIgnored private let player = CodeClipPlayer()
    @ObservationIgnored private var reading: Task<Void, Never>?

    var readingChoice: CodeSpeech.Choice? {
        guard let choice = preferences.read, let catalog,
              SpeechOptions(catalog.tts).model(for: choice) != nil else { return nil }
        return choice
    }

    var callingChoice: CodeSpeech.Choice? {
        guard let choice = preferences.call, let catalog,
              SpeechOptions(catalog.calls).model(for: choice) != nil else { return nil }
        return choice
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func connect(_ client: CodeWorkspaceClient, scope: String?) async {
        let storage = SpeechPreferences.key(server: client.apiRoot, scope: scope)
        if key != storage || workspace == nil || server != client.apiRoot {
            call?.end()
            call = nil
            stop()
            key = storage
            catalog = nil
            server = client.apiRoot
            workspace = client
            let data = storage.flatMap { defaults.data(forKey: $0) }
            preferences = data.flatMap { try? JSONDecoder().decode(SpeechPreferences.self, from: $0) } ?? .init()
        }
        await reload()
    }

    func reload() async {
        guard let workspace else { return }
        let id = UUID()
        epoch = id
        loading = true
        status = nil
        defer { if epoch == id { loading = false } }
        do {
            let result = try await workspace.speechCatalog()
            try Task.checkCancellation()
            guard epoch == id else { return }
            preferences.reconcile(result)
            catalog = result
        } catch {
            guard epoch == id, !Task.isCancelled else { return }
            catalog = nil
            status = Self.message(error)
        }
    }

    static func message(_ error: Error) -> String {
        switch error {
        case NetworkError.apiError(404, _, _), NetworkError.httpError(404, _):
            "Speech isn’t available on this server."
        case NetworkError.apiError(401, _, _), NetworkError.httpError(401, _), NetworkError.missingBearerToken:
            "Reconnect to this server before using voice."
        case NetworkError.apiError(403, _, _), NetworkError.httpError(403, _):
            "Voice access is unavailable for this account."
        case NetworkError.apiError(409, _, _), NetworkError.httpError(409, _):
            "The task or connection changed. Review the latest session and checkout before trying again."
        case NetworkError.apiError(410, _, _), NetworkError.httpError(410, _):
            "The server ended this call. Check recent activity before starting another."
        case NetworkError.apiError(429, _, _), NetworkError.httpError(429, _):
            "The voice service is busy. Try again shortly."
        case let audio as CallAudioError: audio.localizedDescription
        case is URLError: "Connection interrupted. Check your network and try again."
        default: "The voice service couldn’t complete the request. Try again."
        }
    }

    func disconnect() {
        epoch = UUID()
        call?.end()
        call = nil
        stop()
        key = nil
        catalog = nil
        workspace = nil
        loading = false
        preferences = .init()
        status = nil
        playbackError = nil
    }

    /// A disappearing pane can outlive navigation to the next session.
    /// Only stop its own playback, even if the new pane has started speaking.
    func stop(for sessionID: String) {
        guard playback?.sessionID == sessionID else { return }
        stop()
    }

    /// Paging can remove the answer's Stop button while its session stays open.
    func stopEvictedAnswer(for sessionID: String, visibleTurns: Range<Int>) {
        guard case let .answer(session, turn) = playback,
              session == sessionID, !visibleTurns.contains(turn) else { return }
        stop()
    }

    func stop() {
        // Keep the cancelling task until it releases the audio session.
        // A new selection waits for that teardown before starting playback.
        reading?.cancel()
        playback = nil
    }

    func startCall(_ model: VoiceCallModel, choice: CodeSpeech.Choice) {
        guard call?.busy != true, let workspace, choice == callingChoice else { return }
        stop()
        playbackError = nil
        call = model
        model.start(using: workspace, choice: choice, after: reading)
    }

    func toggle(_ source: Playback) {
        guard call?.busy != true else { return }
        let stopping = source == playback
        let previous = reading
        stop()
        playbackError = nil
        guard !stopping, let workspace else { return }
        let id = UUID()
        playID = id
        let choice = readingChoice
        playback = source
        reading = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.playID == id {
                    self.playback = nil
                    self.reading = nil
                }
            }
            do {
                await previous?.value
                var part = 0
                var count = 1
                repeat {
                    try Task.checkCancellation()
                    let recording: CodeSpeech.Recording
                    switch source {
                    case .answer(let session, let turn):
                        guard let choice else { throw NetworkError.invalidResponse }
                        recording = try await workspace.readAnswer(sessionID: session, turn: turn, choice: choice, part: part)
                    case .clip(let session, let message):
                        recording = try await workspace.replayVoice(sessionID: session, messageID: message)
                    }
                    try Task.checkCancellation()
                    guard self.playID == id else { return }
                    guard part == 0 || count == recording.parts else { throw NetworkError.invalidResponse }
                    count = recording.parts
                    try await self.player.play(recording.audio)
                    part += 1
                } while part < count
            } catch {
                guard self.playID == id, !Task.isCancelled else { return }
                self.playbackError = Self.message(error)
            }
        }
    }
}

extension EnvironmentValues {
    @Entry var codeSpeech: CodeSpeechSettings?
}

struct CodeSpeechScope: ViewModifier {
    let workspace: CodeWorkspaceClient
    let catalog: CodeCapabilities?
    @State private var speech = CodeSpeechSettings()
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .environment(\.codeSpeech, speech)
            .preferredColorScheme(speech.preferences.theme.scheme)
            .task(id: catalog.map { $0.draftScope ?? "" }) {
                if let catalog, catalog.available {
                    await speech.connect(workspace, scope: catalog.draftScope)
                } else {
                    speech.disconnect()
                }
            }
            .onChange(of: phase) {
                if phase == .background {
                    speech.call?.end()
                    speech.stop()
                }
            }
            .onDisappear { speech.disconnect() }
            .alert("Playback unavailable", isPresented: Binding(
                get: { speech.playbackError != nil },
                set: { if !$0 { speech.playbackError = nil } }
            )) {
                Button("OK") { speech.playbackError = nil }
            } message: {
                Text(speech.playbackError ?? "")
            }
    }
}
