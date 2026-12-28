#if DEBUG
import AVFoundation
import os
import XCTest
@testable import GaiaCode

final class CallAudioTests: XCTestCase {
    #if os(iOS)
    func testPlaybackHandoffWaitsForPreviouslyQueuedCallTeardown() async {
        let released = OSAllocatedUnfairLock(initialState: false)
        CallAudioGraphQueue.audioSession.async {
            // Represent the blocking native stop on the graph queue.
            Thread.sleep(forTimeInterval: 0.02)
            released.withLock { $0 = true }
        }
        await CallAudioGraphQueue.audioSession.waitForPendingCommands()
        XCTAssertTrue(released.withLock { $0 })
    }
    #endif

    @MainActor
    func testAudioGraphControlKeepsTimerPriorityWhenCalledFromMain() async {
        let queue = CallAudioGraphQueue()

        let immediate = await withCheckedContinuation { done in
            queue.async { done.resume(returning: qos_class_self().rawValue) }
        }
        let delayed = await withCheckedContinuation { done in
            queue.asyncAfter(deadline: .now() + .milliseconds(1)) {
                done.resume(returning: qos_class_self().rawValue)
            }
        }

        XCTAssertEqual(immediate, QOS_CLASS_DEFAULT.rawValue)
        XCTAssertEqual(delayed, QOS_CLASS_DEFAULT.rawValue)
    }

    func testInterruptionDropsBufferedAndLateAudioAcrossResume() throws {
        let input = VoiceInput()
        input.listen(true)
        let old = try XCTUnwrap(input.token)
        let sampled = mach_absolute_time()
        input.append(Data(count: 4_800), token: old)

        XCTAssertFalse(input.resume())
        XCTAssertEqual(old, input.token)
        XCTAssertTrue(input.suspend())
        let firstPause = try XCTUnwrap(input.suspensionID)
        XCTAssertFalse(input.suspend())
        XCTAssertFalse(input.resume(ifCurrent: firstPause))
        XCTAssertTrue(input.active)
        XCTAssertNil(input.token)
        XCTAssertNil(try input.packet())
        XCTAssertNoThrow(try input.verifyDelivery(token: nil, hasAudio: false))
        XCTAssertThrowsError(try input.verifyDelivery(token: old, hasAudio: true))

        XCTAssertTrue(input.resume())
        let fresh = try XCTUnwrap(input.captureToken(hostTime: mach_absolute_time()))
        XCTAssertNotEqual(old, fresh)
        XCTAssertNil(input.captureToken(hostTime: sampled))
        input.append(Data(count: 4_800), token: old)
        XCTAssertNil(try input.packet())
        input.append(Data(count: 4_800), token: fresh)
        XCTAssertEqual(try input.packet()?.count, 4_800)
    }

    func testMuteChoiceSurvivesInterruptionAndHangupWinsOverResume() {
        let input = VoiceInput()
        input.listen(true)
        input.listen(false)
        input.suspend()
        XCTAssertTrue(input.resume())
        XCTAssertNil(input.token)

        input.suspend()
        input.listen(true)
        XCTAssertNil(input.token)
        input.listen(false)
        input.resume()
        XCTAssertNil(input.token)

        input.listen(true)
        XCTAssertNotNil(input.token)
        input.suspend()
        input.revoke()
        XCTAssertFalse(input.resume())
        XCTAssertNil(input.token)
        XCTAssertFalse(input.active)
    }

    func testVoiceProcessingCanRecoverOnlyOneStartupStop() {
        let now = ContinuousClock.now
        var startup = CallAudioStartup(now: now)
        XCTAssertTrue(startup.allowRestart(now: now + .milliseconds(160)))
        XCTAssertFalse(startup.allowRestart(now: now + .milliseconds(225)))

        var settled = CallAudioStartup(now: now)
        XCTAssertFalse(settled.allowRestart(now: now + .seconds(2)))
    }

    func testHangupRevokesMutedInputAndLateCallbacks() throws {
        let input = VoiceInput()
        input.listen(true)
        let token = try XCTUnwrap(input.token)
        input.listen(false)
        XCTAssertTrue(input.active)
        XCTAssertTrue(input.revoke())
        XCTAssertFalse(input.revoke())
        input.listen(true)
        input.append(Data(count: 4_800), token: token)
        XCTAssertNil(try input.packet())
        XCTAssertNil(input.token)
        XCTAssertFalse(input.active)
    }

    #if os(iOS)
    func testVoiceProcessingMayRenegotiateBuiltInChannelsButCannotSwitchHardware() {
        func route(
            rate: Double = 48_000,
            channels: Int = 1,
            output: String = "speaker",
            type: AVAudioSession.Port = .builtInSpeaker
        ) -> CallAudioRoute {
            CallAudioRoute(
                inputs: [.init(uid: "mic", type: .builtInMic)],
                outputs: [.init(uid: output, type: type)],
                sampleRate: rate,
                inputChannels: channels,
                outputChannels: 1,
                category: .playAndRecord,
                mode: .voiceChat
            )
        }

        let speaker = route()
        let array = route(channels: 4)
        XCTAssertTrue(array.canResume(on: speaker))
        XCTAssertTrue(speaker.permits(.routeConfigurationChange, current: array))
        XCTAssertFalse(array.canResume(on: route(channels: 0)))
        XCTAssertFalse(array.canResume(on: route(output: "headphones")))
        XCTAssertTrue(speaker.permits(.categoryChange, current: speaker))
        XCTAssertTrue(speaker.permits(.routeConfigurationChange, current: speaker))
        XCTAssertFalse(speaker.permits(.oldDeviceUnavailable, current: speaker))
        XCTAssertFalse(speaker.permits(.newDeviceAvailable, current: speaker))
        XCTAssertFalse(speaker.permits(.routeConfigurationChange, current: route(rate: 24_000)))
        XCTAssertFalse(speaker.permits(.categoryChange, current: route(output: "headphones")))
        XCTAssertFalse(speaker.permits(nil, current: speaker))

        let headset = route(rate: 16_000, output: "headset", type: .bluetoothHFP)
        let media = route(rate: 16_000, output: "headset", type: .bluetoothA2DP)
        XCTAssertTrue(headset.permits(.routeConfigurationChange, current: headset))
        XCTAssertFalse(headset.permits(.routeConfigurationChange, current: media))
        XCTAssertFalse(headset.permits(.oldDeviceUnavailable, current: speaker))
        XCTAssertFalse(headset.permits(.categoryChange, current: speaker))
    }
    #endif

    func testSlowExchangePreservesTheWholeUtteranceInOrder() throws {
        let input = VoiceInput()
        XCTAssertNil(input.token)
        input.listen(true)
        let token = try XCTUnwrap(input.token)

        var expected = Data()
        for sample in UInt8(0)..<20 {
            let frame = Data(repeating: sample, count: 4_800)
            input.append(frame, token: token)
            expected.append(frame)
        }

        var actual = Data()
        while let frame = try input.packet() {
            XCTAssertEqual(frame.count, 24_000)
            actual.append(frame)
        }
        XCTAssertEqual(actual, expected)
    }

    func testExcessiveCaptureDelayStopsBeforeSendingPartialCommands() throws {
        let input = VoiceInput()
        input.listen(true)
        let token = try XCTUnwrap(input.token)
        input.append(Data(count: 4 * 48_000), token: token)
        input.append(Data(count: 4_800), token: token)
        XCTAssertThrowsError(try input.packet()) { error in
            XCTAssertEqual(error as? CallAudioError, .slowConnection)
        }
        XCTAssertNil(input.token)
    }

    func testMuteClearsCaptureAndRejectsInFlightSamples() throws {
        let input = VoiceInput()
        input.listen(true)
        let beforeMute = try XCTUnwrap(input.token)
        input.append(Data(count: 4_800), token: beforeMute)
        input.listen(false)
        input.listen(true)
        input.append(Data(count: 4_800), token: beforeMute)
        XCTAssertNil(try input.packet())

        let current = try XCTUnwrap(input.token)
        input.append(Data(count: 2_400), token: current)
        XCTAssertNil(try input.packet())
        input.append(Data(count: 2_400), token: current)
        XCTAssertEqual(try input.packet()?.count, 4_800)
        input.listen(false)
        XCTAssertNil(input.token)
    }

    #if os(macOS)
    func testVoiceProcessorMatchesHardwareRateAndDiscardsAuxiliaryMicrophones() throws {
        let layout = try XCTUnwrap(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | 9))
        let source = AVAudioFormat(standardFormatWithSampleRate: 48_000, channelLayout: layout)
        let target = try XCTUnwrap(AVAudioFormat(
            commonFormat: .pcmFormatInt16, sampleRate: 24_000, channels: 1, interleaved: false))
        let converter = try XCTUnwrap(AVAudioConverter(from: source, to: target))
        let speaker = try CodeCallAudio.configureVoiceProcessor(source: source, converter: converter)

        XCTAssertEqual(speaker.sampleRate, source.sampleRate)
        XCTAssertEqual(speaker.channelCount, 1)
        XCTAssertEqual(converter.channelMap, [0])

        let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: source, frameCapacity: 4_800))
        input.frameLength = input.frameCapacity
        let channels = try XCTUnwrap(input.floatChannelData)
        for channel in 0..<Int(source.channelCount) {
            channels[channel].update(repeating: channel == 0 ? 0 : 0.5, count: Int(input.frameLength))
        }

        let packet = try XCTUnwrap(CodeCallAudio.convert(input, to: target, using: converter))
        XCTAssertFalse(packet.isEmpty)
        XCTAssertTrue(packet.allSatisfy { $0 == 0 })
    }
    #endif

    func testConvertSyntheticMonoDeviceFramesToPCM16() throws {
        let source = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let target = try XCTUnwrap(AVAudioFormat(
            commonFormat: .pcmFormatInt16, sampleRate: 24_000, channels: 1, interleaved: false))
        let converter = try XCTUnwrap(AVAudioConverter(from: source, to: target))
        let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: source, frameCapacity: 9_600))
        input.frameLength = 9_600
        input.floatChannelData?[0].initialize(repeating: 0.25, count: 9_600)

        // The resampler primes its internal buffer on the first call and
        // returns the remaining frames in subsequent packets.
        var samples = Data()
        for _ in 0..<12 {
            samples.append(try XCTUnwrap(CodeCallAudio.convert(input, to: target, using: converter)))
        }
        let expected = 12 * 9_600
        XCTAssertEqual(Double(samples.count), Double(expected), accuracy: 2048)
        guard samples.count > 2002 else { return XCTFail("No PCM samples") }
        let mid = samples.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 2000, as: Int16.self) }
        XCTAssertEqual(Double(mid), 8192, accuracy: 25)
    }

    func testServerCloseWaitsForLastBufferAndHangupClearsImmediately() throws {
        var queue = CallPlaybackBuffer()
        var completed = 0

        XCTAssertNil(queue.drain { completed += 1 })
        XCTAssertEqual(completed, 1)

        let first = try queue.schedule(12_000)
        let second = try queue.schedule(24_000)
        XCTAssertEqual(queue.drain { completed += 1 }, 3.5)
        queue.rendered(24_000, generation: second)
        XCTAssertEqual(completed, 1)
        queue.rendered(12_000, generation: first)
        XCTAssertEqual(completed, 2)

        let interrupted = try queue.schedule(12_000)
        XCTAssertNotNil(queue.drain { completed += 1 })
        queue.clear()
        XCTAssertEqual(completed, 3)
        let next = try queue.schedule(1_600)
        queue.rendered(12_000, generation: interrupted)
        XCTAssertEqual(queue.frames, 1_600)
        queue.rendered(1_600, generation: next)
        XCTAssertEqual(queue.frames, 0)
        XCTAssertEqual(completed, 3)
    }

    func testRepeatedPausesDoNotAccumulatePlaybackOrLeakMutedSamples() throws {
        let input = VoiceInput()
        let samples = Data(repeating: 128, count: 4_800)
        var playback = CallPlaybackBuffer()
        input.listen(true)

        // Three hours of 100 ms packets with a mute/unmute every minute.
        for index in 0..<108_000 {
            let token = try XCTUnwrap(input.token)
            if index.isMultiple(of: 600) {
                input.listen(false)
                input.listen(true)
                input.append(samples, token: token)
                XCTAssertNil(try input.packet())
                continue
            }

            input.append(samples, token: token)
            let packet = try XCTUnwrap(input.packet())
            let generation = try playback.schedule(packet.count / 2)
            playback.rendered(packet.count / 2, generation: generation)
        }

        XCTAssertNil(try input.packet())
        XCTAssertEqual(playback.frames, 0)
        _ = try playback.schedule(24_000 * 30)
        XCTAssertThrowsError(try playback.schedule(1))
        playback.clear()
        XCTAssertEqual(playback.frames, 0)
    }

    func testHeadsetFormatsConvertTo24kWithoutDroppingPauses() throws {
        let target = try XCTUnwrap(AVAudioFormat(
            commonFormat: .pcmFormatInt16, sampleRate: 24_000, channels: 1, interleaved: false))

        for rate in [8_000, 16_000, 24_000, 44_100, 48_000] {
            let source = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1))
            let converter = try XCTUnwrap(AVAudioConverter(from: source, to: target))
            let frames = AVAudioFrameCount(rate / 10)
            let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: source, frameCapacity: frames))
            input.frameLength = frames

            var received = 0
            for index in 0..<40 {
                let silence = (5...34).contains(index)
                input.floatChannelData?[0].update(repeating: silence ? 0 : 0.25, count: Int(frames))
                let packet = try XCTUnwrap(CodeCallAudio.convert(input, to: target, using: converter))
                received += packet.count

                if index == 18 { XCTAssertTrue(packet.allSatisfy { $0 == 0 }) }
                if index == 38 { XCTAssertTrue(packet.contains { $0 != 0 }) }
            }
            XCTAssertEqual(Double(received), 4 * 48_000, accuracy: 2_048, "Source rate \(rate)")
        }
    }
}
#endif
