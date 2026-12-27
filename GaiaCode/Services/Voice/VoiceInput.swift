import Foundation

/// The exchange accepts up to 500 ms of mono PCM16 at 24 kHz. Buffer short
/// stalls in order. Never turn a missing word into a different voice command.
final class VoiceInput: @unchecked Sendable {
    private static let packetBytes = 24_000
    private static let maximumBytes = 48_000 * 4

    private let lock = NSLock()
    private var epoch = 0
    private var revoked = false
    private var enabled = false
    private var overflowed = false
    private var pending = Data()

    var active: Bool { lock.withLock { !revoked } }

    /// Mute can be undone. An interruption or hangup is terminal even if
    /// it arrives while a start or a tap is already on another queue.
    @discardableResult
    func revoke() -> Bool {
        lock.withLock {
            guard !revoked else { return false }
            revoked = true
            enabled = false
            pending.removeAll(keepingCapacity: false)
            return true
        }
    }

    func listen(_ enabled: Bool) {
        lock.withLock {
            guard !revoked else { return }
            epoch &+= 1
            self.enabled = enabled
            overflowed = false
            pending.removeAll(keepingCapacity: false)
        }
    }

    var token: Int? { lock.withLock { enabled && !overflowed ? epoch : nil } }

    func verifyDelivery(token: Int?, hasAudio: Bool) throws {
        try lock.withLock {
            guard !revoked else { throw CancellationError() }
            guard !overflowed else { throw CallAudioError.slowConnection }
            if hasAudio, !enabled || token != epoch { throw CallAudioError.interrupted }
        }
    }

    func append(_ pcm: Data, token: Int) {
        lock.withLock {
            guard enabled, !overflowed, epoch == token, pcm.count.isMultiple(of: 2) else { return }
            guard pcm.count <= Self.maximumBytes - pending.count else {
                overflowed = true
                pending.removeAll(keepingCapacity: false)
                return
            }
            pending.append(pcm)
        }
    }

    func packet() throws -> Data? {
        try lock.withLock {
            guard !overflowed else { throw CallAudioError.slowConnection }
            guard enabled, pending.count >= 4_800 else { return nil }
            let result = Data(pending.prefix(Self.packetBytes))
            pending.removeFirst(result.count)
            return result
        }
    }
}
