import Foundation
import GaiaSDK

/// The server can replay only the most recent acknowledgement. Hold one immutable
/// frame across a brief handoff and never move the sequence forward on failure.
struct VoiceFrameDelivery {
    private struct MutedBeforeUpload: Error {}

    private let input: VoiceInput
    private let token: Int?
    private let captureDeadline: ContinuousClock.Instant
    let pcm: Data?
    let text: String?

    init(input: VoiceInput, text: String?, muted: Bool, now: ContinuousClock.Instant = .now) throws {
        self.input = input
        self.text = text
        token = input.token
        // The microphone can be unmuted during a text send or an empty poll.
        // Reserve 500 ms of the four-second buffer for scheduling and catch-up.
        captureDeadline = now + .milliseconds(3500)
        pcm = text == nil && !muted ? try input.packet() : nil
    }

    private init(pollingAfter frame: Self) {
        input = frame.input
        token = nil
        captureDeadline = frame.captureDeadline
        pcm = nil
        text = nil
    }

    func attemptDeadline(now: ContinuousClock.Instant = .now) -> ContinuousClock.Instant {
        min(captureDeadline, now + .milliseconds(1500))
    }

    /// Recheck after waits, including lease renewal inside the SDK. Even a
    /// completed mute/unmute cycle invalidates previously captured samples.
    func check() throws {
        try Task.checkCancellation()
        try input.verifyDelivery(token: token, hasAudio: pcm != nil)
        guard ContinuousClock.now < captureDeadline else { throw CallAudioError.slowConnection }
    }

    /// Only this preflight can establish that a mute prevented dispatch.
    /// Transport errors after dispatch may have lost an acknowledgement.
    func beforeUpload() throws {
        do {
            try check()
        } catch CallAudioError.interrupted {
            throw MutedBeforeUpload()
        }
    }

    @MainActor
    func deliver<T>(
        _ send: (Self) async throws -> T,
        retry: (Duration) async throws -> Void
    ) async throws -> T {
        var failures = 0
        var frame = self
        while true {
            do {
                try frame.beforeUpload()
                return try await send(frame)
            } catch is MutedBeforeUpload {
                // No bytes reached the network on the first attempt. Use
                // that sequence for an empty poll, retaining the deadline.
                // Never change a frame that might already be on the server.
                guard failures == 0, frame.pcm != nil else { throw CallAudioError.interrupted }
                frame = Self(pollingAfter: frame)
            } catch {
                guard let pause = Self.backoff(error, failures: failures) else { throw error }
                try frame.check()
                if ContinuousClock.now + pause >= captureDeadline { throw error }
                failures += 1
                try await retry(pause)
            }
        }
    }

    static func shouldFinishPlayback(after error: Error) -> Bool {
        backoff(error, failures: 0) != nil || error as? CallAudioError == .slowConnection
    }

    private static func backoff(_ error: Error, failures: Int) -> Duration? {
        let delays = [120, 420, 950]
        guard failures < delays.count else { return nil }
        switch error {
        case let url as URLError:
            switch url.code {
            case .timedOut where failures == 0, .networkConnectionLost, .notConnectedToInternet,
                 .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
                break
            default:
                return nil
            }
        case NetworkError.apiError(let status, _, _), NetworkError.httpError(let status, _):
            guard [502, 503, 504].contains(status) else { return nil }
        default:
            return nil
        }
        return .milliseconds(delays[failures])
    }
}
