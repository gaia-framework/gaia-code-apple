import Darwin
import Foundation

/// The exchange accepts up to 500 ms of mono PCM16 at 24 kHz. Buffer short
/// stalls in order. Never turn a missing word into a different voice command.
final class VoiceInput: @unchecked Sendable {
    private static let packetBytes = 24_000
    private static let maximumBytes = 48_000 * 4

    private let lock = NSLock()
    private var epoch = 0
    private var revoked = false
    private var wantsMicrophone = false
    private var interruption: Int?
    private var captureStart: UInt64 = 0
    private var overflowed = false
    private var pending = Data()

    var active: Bool { lock.withLock { !revoked } }
    var suspensionID: Int? { lock.withLock { revoked ? nil : interruption } }
    var suspended: Bool { suspensionID != nil }

    private var enabled: Bool { wantsMicrophone && interruption == nil && !revoked }

    private func invalidateCapture() {
        epoch &+= 1
        captureStart = mach_absolute_time()
        overflowed = false
        pending.removeAll(keepingCapacity: false)
    }

    /// Hangup is terminal, including for callbacks already queued for resume.
    @discardableResult
    func revoke() -> Bool {
        lock.withLock {
            guard !revoked else { return false }
            revoked = true
            invalidateCapture()
            return true
        }
    }

    func listen(_ enabled: Bool) {
        lock.withLock {
            guard !revoked else { return }
            wantsMicrophone = enabled
            invalidateCapture()
        }
    }

    /// A system interruption blocks capture without changing the user's mute choice.
    @discardableResult
    func suspend() -> Bool {
        lock.withLock {
            guard !revoked else { return false }
            let wasRunning = interruption == nil
            invalidateCapture()
            // Even another begin while paused invalidates a resume in flight.
            interruption = epoch
            return wasRunning
        }
    }

    @discardableResult
    func resume(ifCurrent expected: Int? = nil) -> Bool {
        lock.withLock {
            guard !revoked, let interruption, expected == nil || expected == interruption else { return false }
            self.interruption = nil
            invalidateCapture()
            return true
        }
    }

    var token: Int? { lock.withLock { enabled && !overflowed ? epoch : nil } }

    /// The tap can deliver a buffer recorded before the last unmute.
    func captureToken(hostTime: UInt64) -> Int? {
        lock.withLock {
            guard enabled, !overflowed, hostTime >= captureStart else { return nil }
            return epoch
        }
    }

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
