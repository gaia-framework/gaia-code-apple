import AVFoundation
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
    private let queue = DispatchQueue(label: "org.gaiaframework.code.call", qos: .userInitiated)
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var observers: [NSObjectProtocol] = []
    private var tapped = false
    private var buffered = 0
    private var generation = 0
    private var ownsSession = false
    #if os(iOS)
    private var startup: CallAudioStartup?
    private var route: CallAudioRoute?
    #endif
    private var tapFormat: AVAudioFormat?

    static func permission() async -> Bool {
        #if os(iOS)
        await AVAudioApplication.requestRecordPermission()
        #else
        await AVCaptureDevice.requestAccess(for: .audio)
        #endif
    }

    func start(onFailure: @escaping @Sendable () -> Void) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                do {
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
        guard route == CallAudioRoute.current(.sharedInstance()) else { throw CallAudioError.interrupted }
        if !engine.isRunning {
            guard startup?.allowRestart() == true else { throw CallAudioError.interrupted }
            try startEngine(engine)
            guard route == CallAudioRoute.current(.sharedInstance()),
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
        try session.setPreferredSampleRate(24_000)
        try session.setPreferredIOBufferDuration(0.02)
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
        tapFormat = source
        let input = self.input
        let interrupted: @Sendable () -> Void = {
            if input.revoke() { failure() }
        }
        let frames = AVAudioFrameCount(ceil(source.sampleRate / 10))
        engine.inputNode.installTap(onBus: 0, bufferSize: frames, format: source) { buffer, _ in
            guard let token = input.token else { return }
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
                guard let self, let engine, self.engine === engine, input.active else { return }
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
        for name in [AVAudioSession.interruptionNotification, AVAudioSession.mediaServicesWereResetNotification] {
            observers.append(center.addObserver(forName: name, object: session, queue: nil) { _ in interrupted() })
        }
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session,
                                            queue: nil) { notification in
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
                guard buffered + count <= 24_000 * 30 else {
                    done.resume(throwing: CallAudioError.overrun)
                    return
                }
                guard let buffer = AVAudioPCMBuffer(pcmFormat: player.outputFormat(forBus: 0),
                                                    frameCapacity: AVAudioFrameCount(count)),
                      let samples = buffer.floatChannelData?[0] else {
                    done.resume(throwing: CallAudioError.malformed)
                    return
                }
                buffer.frameLength = AVAudioFrameCount(count)
                data.withUnsafeBytes { raw in
                    for i in 0..<count {
                        samples[i] = Float(raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self)) / 32768
                    }
                }
                buffered += count
                let epoch = generation
                player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                    self?.queue.async { [weak self] in
                        guard let self, self.generation == epoch else { return }
                        self.buffered -= count
                    }
                }
                if !player.isPlaying { player.play() }
                done.resume()
            }
        }
    }

    func interrupt() {
        queue.async { [self] in
            generation &+= 1
            buffered = 0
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
        #endif
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        generation &+= 1
        buffered = 0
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
