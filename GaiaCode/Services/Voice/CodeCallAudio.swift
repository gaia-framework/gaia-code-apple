import AVFoundation
import Foundation

enum CallAudioError: LocalizedError {
    case denied, unavailable, malformed, interrupted, overrun, slowConnection

    var errorDescription: String? {
        switch self {
        case .denied: "Microphone access is off. Allow GAIA Code in System Settings to start a call."
        case .unavailable: "Audio is unavailable. Check the microphone and speaker, then reconnect."
        case .malformed: "This audio couldn’t be played."
        case .interrupted: "Audio was interrupted. Check your audio device and start a new call."
        case .overrun: "Playback fell behind. Start a new call when the connection is stable."
        case .slowConnection: "Audio couldn’t reach the server in time. Check task activity before calling again."
        }
    }
}

/// One fresh device per call. All engine mutations run on the same serial queue.
final class CodeCallAudio: @unchecked Sendable {
    let input = VoiceInput()
    #if os(iOS)
    private let queue = CallAudioGraphQueue.audioSession
    #else
    private let queue = CallAudioGraphQueue()
    #endif
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var observers: [NSObjectProtocol] = []
    private var tapped = false
    private var playbackQueue = CallPlaybackBuffer()
    private var ownsSession = false
    #if os(iOS)
    private var startup: CallAudioStartup?
    private var route: CallAudioRoute?
    private var pauseChanged: (@Sendable (Bool) -> Void)?
    private var failCall: (@Sendable () -> Void)?
    #endif
    private var tapFormat: AVAudioFormat?

    static func permission() async -> Bool {
        #if os(iOS)
        await AVAudioApplication.requestRecordPermission()
        #else
        await AVCaptureDevice.requestAccess(for: .audio)
        #endif
    }

    func start(
        onPause: (@Sendable (Bool) -> Void)? = nil,
        onFailure: @escaping @Sendable () -> Void
    ) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                do {
                    #if os(iOS)
                    pauseChanged = onPause
                    failCall = onFailure
                    #endif
                    try configure(onFailure)
                    done.resume()
                } catch {
                    release()
                    done.resume(throwing: CallAudioError.unavailable)
                }
            }
        }
    }

    private func startEngine(_ engine: AVAudioEngine) throws {
        guard input.active else { throw CallAudioError.interrupted }
        try engine.start()
        guard input.active, engine.isRunning else {
            engine.stop()
            throw CallAudioError.interrupted
        }
    }

    /// Called only on the graph queue. A native notification can race the
    /// first playback packet, so both paths validate the same graph.
    private func ensureReady(_ engine: AVAudioEngine) throws {
        guard input.active, let tapFormat,
              tapFormat.isEqual(engine.inputNode.outputFormat(forBus: 0)) else { throw CallAudioError.interrupted }
        #if os(iOS)
        guard let route, route.canResume(on: .current(.sharedInstance())) else { throw CallAudioError.interrupted }
        if !engine.isRunning {
            guard startup?.allowRestart() == true else { throw CallAudioError.interrupted }
            try startEngine(engine)
            guard route.canResume(on: .current(.sharedInstance())),
                  tapFormat.isEqual(engine.inputNode.outputFormat(forBus: 0)) else { throw CallAudioError.interrupted }
        }
        #else
        guard engine.isRunning else { throw CallAudioError.interrupted }
        #endif
    }

    private func configure(_ failure: @escaping @Sendable () -> Void) throws {
        guard input.active else { throw CallAudioError.interrupted }
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        #if targetEnvironment(simulator)
        let mode = AVAudioSession.Mode.default
        #else
        let mode = AVAudioSession.Mode.voiceChat
        #endif
        try session.setCategory(.playAndRecord, mode: mode, options: [.defaultToSpeaker, .allowBluetoothHFP])
        // HFP accessories negotiate their own hardware rate and packet size.
        // These are preferences only. Validate the actual format below.
        try? session.setPreferredSampleRate(24_000)
        try? session.setPreferredIOBufferDuration(0.02)
        try session.setActive(true)
        ownsSession = true
        #endif

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        self.engine = engine
        self.player = player
        #if !targetEnvironment(simulator)
        try engine.inputNode.setVoiceProcessingEnabled(true)
        #endif
        engine.attach(player)
        guard let playback = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1) else {
            throw CallAudioError.unavailable
        }
        engine.connect(player, to: engine.mainMixerNode, format: playback)

        let source = engine.inputNode.outputFormat(forBus: 0)
        guard source.sampleRate.isFinite, source.sampleRate > 0, source.channelCount > 0,
              let pcm = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 24_000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: source, to: pcm)
        else { throw CallAudioError.unavailable }

        #if os(macOS)
        let speaker = try Self.configureVoiceProcessor(source: source, converter: converter)
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: speaker)
        #endif

        tapFormat = source
        let input = self.input
        let interrupted: @Sendable () -> Void = {
            if input.revoke() { failure() }
        }

        let frames = AVAudioFrameCount(ceil(source.sampleRate / 10))
        let capture = CaptureEpoch()
        engine.inputNode.installTap(onBus: 0, bufferSize: frames, format: source) { buffer, time in
            guard time.isHostTimeValid, let token = input.captureToken(hostTime: time.hostTime) else { return }
            capture.prepare(converter, token: token)
            guard buffer.format.isEqual(source), let bytes = Self.convert(buffer, to: pcm, using: converter) else {
                interrupted()
                return
            }
            input.append(bytes, token: token)
        }
        tapped = true
        engine.prepare()

        let check: @Sendable () -> Void = { [weak self, weak engine] in
            self?.queue.async { [weak self, weak engine] in
                guard let self, let engine, self.engine === engine, input.active, !input.suspended else { return }
                do { try self.ensureReady(engine) }
                catch { interrupted() }
            }
        }

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                            queue: nil) { _ in check() })
        #if os(iOS)
        let original = CallAudioRoute.current(session)
        route = original
        observers += CallAudioInterruptions.observe(
            session,
            pause: { [weak self] in self?.pauseForInterruption() },
            resume: { [weak self] in self?.resumeAudio() }
        )
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                                            object: session, queue: nil) { _ in interrupted() })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session,
                                            queue: nil) { notification in
            guard !input.suspended else { return }
            let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            let reason = raw.flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            guard original.permits(reason, current: .current(session)) else {
                interrupted()
                return
            }
            check()
        })
        #endif

        try startEngine(engine)
        #if os(iOS)
        startup = CallAudioStartup()
        #endif
    }

    /// Only the serial input tap touches this converter. Discard any
    /// resampler history on the first buffer after mute or an interruption.
    private final class CaptureEpoch: @unchecked Sendable {
        private var previous: Int?

        func prepare(_ converter: AVAudioConverter, token: Int) {
            if let previous, previous != token { converter.reset() }
            previous = token
        }
    }

    #if os(iOS)
    func pauseForInterruption() {
        guard input.suspend() else { return }
        queue.async { [self] in
            guard input.suspended else { return }
            playbackQueue.clear()
            player?.stop()
            engine?.pause()
            pauseChanged?(true)
        }
    }

    func resumeAudio() {
        guard let interruption = input.suspensionID else { return }
        queue.async { [self] in
            guard input.suspensionID == interruption, let engine else { return }
            let session = AVAudioSession.sharedInstance()
            // A manual attempt can precede the end of another app's call.
            // Keep text and hangup available while that app still owns audio.
            do { try session.setActive(true) }
            catch { return }

            do {
                guard let route, route.canResume(on: .current(session)),
                      tapFormat?.isEqual(engine.inputNode.outputFormat(forBus: 0)) == true
                else { throw CallAudioError.interrupted }
                if !engine.isRunning { try startEngine(engine) }
                startup = CallAudioStartup()
                try ensureReady(engine)
                if input.resume(ifCurrent: interruption) {
                    pauseChanged?(false)
                } else {
                    engine.pause()
                }
            } catch {
                guard input.suspensionID == interruption else { return }
                if input.revoke() { failCall?() }
            }
        }
    }
    #endif

    #if os(macOS)
    /// VoiceProcessingIO can negotiate a 48 kHz microphone while the mixer defaults
    /// to 44.1 kHz. Its input and output must agree before the engine starts.
    static func configureVoiceProcessor(source: AVAudioFormat, converter: AVAudioConverter) throws -> AVAudioFormat {
        guard let speaker = AVAudioFormat(standardFormatWithSampleRate: source.sampleRate, channels: 1) else {
            throw CallAudioError.unavailable
        }

        // Use the processed voice channel, excluding auxiliary microphone channels.
        converter.channelMap = [0]
        return speaker
    }
    #endif

    static func convert(_ buffer: AVAudioPCMBuffer, to format: AVAudioFormat, using converter: AVAudioConverter) -> Data? {
        let frames = ceil(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate)
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames) + 64)
        else { return nil }

        var consumed = false
        var error: NSError?
        let result = converter.convert(to: output, error: &error) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        guard result != .error, error == nil, let samples = output.int16ChannelData?[0] else { return nil }
        return Data(bytes: samples, count: Int(output.frameLength) * 2)
    }

    func play(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                guard let player, let engine, input.active else {
                    done.resume(throwing: CallAudioError.interrupted)
                    return
                }
                #if os(iOS)
                if input.suspended {
                    // The transcript and original audio remain in call history.
                    // Don't play a backlog over the user's next utterance.
                    done.resume()
                    return
                }
                if startup != nil {
                    do { try ensureReady(engine) }
                    catch {
                        done.resume(throwing: error)
                        return
                    }
                    startup = nil
                }
                #endif
                guard engine.isRunning else {
                    done.resume(throwing: CallAudioError.interrupted)
                    return
                }
                let count = data.count / 2
                let epoch: Int
                do {
                    epoch = try playbackQueue.schedule(count)
                } catch {
                    done.resume(throwing: error)
                    return
                }

                guard let buffer = AVAudioPCMBuffer(pcmFormat: player.outputFormat(forBus: 0),
                                                    frameCapacity: AVAudioFrameCount(count)),
                      let samples = buffer.floatChannelData?[0] else {
                    playbackQueue.rendered(count, generation: epoch)
                    done.resume(throwing: CallAudioError.malformed)
                    return
                }
                buffer.frameLength = AVAudioFrameCount(count)
                data.withUnsafeBytes { raw in
                    for i in 0..<count {
                        samples[i] = Float(raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self)) / 32768
                    }
                }

                player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                    self?.played(count, generation: epoch)
                }
                if !player.isPlaying { player.play() }
                done.resume()
            }
        }
    }

    private func played(_ count: Int, generation: Int) {
        queue.async { [weak self] in
            self?.playbackQueue.rendered(count, generation: generation)
        }
    }

    /// A closed batch can include the last words of a reply. Stop accepting
    /// input immediately while the speaker finishes. Hangup never waits here.
    func finishPlayback() async {
        input.listen(false)

        await withCheckedContinuation { continuation in
            queue.async { [self] in
                let timeout = playbackQueue.drain { continuation.resume() }
                if let timeout {
                    queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                        self?.playbackQueue.clear()
                    }
                }
            }
        }
    }

    func interrupt() {
        queue.async { [self] in
            playbackQueue.clear()
            player?.stop()
        }
    }

    func stop() {
        input.revoke()
        queue.async { [self] in release() }
    }

    private func release() {
        input.revoke()
        tapFormat = nil
        #if os(iOS)
        startup = nil
        route = nil
        pauseChanged = nil
        failCall = nil
        #endif
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        playbackQueue.clear()
        player?.stop()
        if tapped { engine?.inputNode.removeTap(onBus: 0) }
        tapped = false
        engine?.stop()
        player = nil
        engine = nil
        #if os(iOS)
        if ownsSession { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        ownsSession = false
        #endif
    }
}
