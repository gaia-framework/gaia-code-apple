import Dispatch

/// Serializes graph changes, including playback cancellation. AVAudioPlayerNode.stop()
/// waits for a default-priority AVFAudio timer. A caller on the main thread must
/// not promote that wait. The device still owns the render and capture threads.
struct CallAudioGraphQueue: Sendable {
    #if os(iOS)
    // All calls use the same AVAudioSession. A new graph must start after
    // the previous graph's queued teardown, even when changing tasks.
    static let audioSession = Self()

    func waitForPendingCommands() async {
        await withCheckedContinuation { done in
            async { done.resume() }
        }
    }
    #endif

    private let queue = DispatchQueue(label: "org.gaiaframework.code.call", qos: .default)

    func async(_ work: @escaping @Sendable () -> Void) {
        queue.async(qos: .default, flags: .enforceQoS, execute: work)
    }

    func asyncAfter(deadline: DispatchTime, _ work: @escaping @Sendable () -> Void) {
        queue.asyncAfter(deadline: deadline, qos: .default, flags: .enforceQoS, execute: work)
    }
}
