import Foundation

/// Accessed only on the audio graph queue. Callback order may differ from
/// submission order, and stopped buffers can complete after the next reply.
struct CallPlaybackBuffer {
    private static let sampleRate = 24_000
    private static let maximumFrames = sampleRate * 30

    private(set) var generation = 0
    private(set) var frames = 0
    private var onEmpty: (() -> Void)?

    mutating func schedule(_ count: Int) throws -> Int {
        guard count > 0 else { throw CallAudioError.malformed }
        guard count <= Self.maximumFrames - frames else { throw CallAudioError.overrun }

        frames += count
        return generation
    }

    mutating func rendered(_ count: Int, generation: Int) {
        guard self.generation == generation else { return }

        frames -= count
        if frames == 0 { finish() }
    }

    /// Used once on server close or transport failure. Allow extra time for
    /// the device latency, but never wait forever on a lost native callback.
    mutating func drain(_ completion: @escaping () -> Void) -> TimeInterval? {
        guard frames > 0 else {
            completion()
            return nil
        }

        onEmpty = completion
        return Double(frames) / Double(Self.sampleRate) + 2
    }

    mutating func clear() {
        generation &+= 1
        frames = 0
        finish()
    }

    private mutating func finish() {
        let completion = onEmpty
        onEmpty = nil
        completion?()
    }
}
