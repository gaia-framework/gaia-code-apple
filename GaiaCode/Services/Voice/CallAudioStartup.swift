import AVFoundation
import Foundation

/// A stop caused by starting VoiceProcessingIO may be retried once, before
/// playback and only on the original device and format.
struct CallAudioStartup {
    private let deadline: ContinuousClock.Instant
    private var attempted = false

    init(now: ContinuousClock.Instant = .now) {
        deadline = now.advanced(by: .seconds(1))
    }

    mutating func allowRestart(now: ContinuousClock.Instant = .now) -> Bool {
        guard !attempted, now <= deadline else { return false }
        attempted = true
        return true
    }
}

#if os(iOS)
/// The voice session and tap can use different formats. Check the hardware
/// route separately from the converter input before reusing either.
struct CallAudioRoute: Equatable, Sendable {
    struct Port: Equatable, Sendable {
        let uid: String
        let type: AVAudioSession.Port
    }

    let inputs: [Port]
    let outputs: [Port]
    let sampleRate: Double
    let inputChannels: Int
    let outputChannels: Int
    let category: AVAudioSession.Category
    let mode: AVAudioSession.Mode

    static func current(_ session: AVAudioSession) -> Self {
        let route = session.currentRoute
        return Self(
            inputs: route.inputs.map { Port(uid: $0.uid, type: $0.portType) },
            outputs: route.outputs.map { Port(uid: $0.uid, type: $0.portType) },
            sampleRate: session.sampleRate,
            inputChannels: session.inputNumberOfChannels,
            outputChannels: session.outputNumberOfChannels,
            category: session.category,
            mode: session.mode
        )
    }

    func permits(_ reason: AVAudioSession.RouteChangeReason?, current: Self) -> Bool {
        guard reason == .categoryChange || reason == .routeConfigurationChange else { return false }
        return !inputs.isEmpty && !outputs.isEmpty && self == current
    }
}
#endif
