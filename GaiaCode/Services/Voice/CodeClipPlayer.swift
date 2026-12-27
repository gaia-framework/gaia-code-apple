import AVFoundation

/// Keep media decoding, playback and audio-session activation off the main
/// thread. A cancelled playback owns its player until its cleanup completes.
actor CodeClipPlayer {
    func play(_ data: Data) async throws {
        try Task.checkCancellation()
        #if os(iOS)
        // Hangup revokes capture synchronously, but the old graph can still
        // be deactivating this session when the user requests a recording.
        await CallAudioGraphQueue.audioSession.waitForPendingCommands()
        try Task.checkCancellation()
        #endif
        let player = try AVAudioPlayer(data: data)
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .spokenAudio)
        try session.setActive(true)
        defer { try? session.setActive(false, options: .notifyOthersOnDeactivation) }
        #endif

        try Task.checkCancellation()
        guard player.play() else { throw CallAudioError.unavailable }
        defer { player.stop() }
        while player.isPlaying {
            try await Task.sleep(for: .milliseconds(80))
        }
        try Task.checkCancellation()
        // AVAudioPlayer resets currentTime on normal completion. A partially
        // played chunk must not restart audio with the next part.
        if player.currentTime > 0 && player.currentTime + 0.1 < player.duration {
            throw CallAudioError.interrupted
        }
    }
}
