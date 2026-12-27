#if DEBUG
import AVFoundation
import GaiaSDK
import XCTest
@testable import GaiaCode

final class SpeechTests: XCTestCase {
    func testArchiveJoinsOneCallAcrossPagesAndBoundsBothDirections() throws {
        func page(_ start: Int) throws -> CodeSpeech.HistoryPage {
            let messages = (start..<(start + 80)).map { index in
                ["id": String(index), "speaker": "assistant", "text": "Line \(index)",
                 "callId": index < 140 ? "first" : "second"]
            }
            var fields: [String: Any] = ["messages": messages]
            if start > 0 { fields["before"] = String(start) }
            if start < 240 { fields["after"] = String(start + 79) }
            return try JSONDecoder().decode(CodeSpeech.HistoryPage.self,
                                            from: JSONSerialization.data(withJSONObject: fields))
        }

        var window = try VoiceHistoryWindow(messages: page(240).messages, before: "240")
        window = try VoiceHistoryWindow(extending: window, with: page(160), earlier: true)
        XCTAssertEqual(VoiceTranscriptGroup.groups(window.messages[...]).count, 1)
        XCTAssertNil(window.after)
        XCTAssertEqual(window.before, "160")
        window = try VoiceHistoryWindow(extending: window, with: page(80), earlier: true)
        XCTAssertEqual(VoiceTranscriptGroup.groups(window.messages[...]).map(\.messages.count), [60, 100])
        XCTAssertEqual(window.after, "239")
        XCTAssertEqual(window.before, "80")
        window = try VoiceHistoryWindow(extending: window, with: page(0), earlier: true)
        XCTAssertEqual(window.after, "159")
        XCTAssertNil(window.before)
        XCTAssertEqual(window.messages.count, 160)

        for start in [160, 240] {
            window = try VoiceHistoryWindow(extending: window, with: page(start), earlier: false)
            XCTAssertEqual(window.messages.count, 160)
            XCTAssertEqual(window.before, String(start - 80))
            XCTAssertEqual(window.messages.last?.id, String(start + 79))
        }

        XCTAssertNil(window.after)
        XCTAssertThrowsError(try VoiceHistoryWindow(extending: window, with: page(160), earlier: true))
    }

    @MainActor
    func testSelectedSessionLoadsCollapsedHistoryWithoutJoiningOrReplacingNewRows() async throws {
        let workspace = DocumentsPreview.fixtureWorkspace(voice: true)
        let call = VoiceCallModel(sessionID: "calendar", preparing: false)
        let stale = Task { await call.history(using: workspace) }
        stale.cancel()
        await stale.value
        XCTAssertTrue(call.messages.isEmpty)
        XCTAssertNil(call.error)

        await call.history(using: workspace)
        XCTAssertEqual(call.state, .idle)
        XCTAssertFalse(call.preparing)
        XCTAssertFalse(call.historyExpanded)
        XCTAssertEqual(call.savedRows.map(\.id), ["saved-question", "saved-answer"])

        let response = Data(#"{"id":"new","speaker":"assistant","text":"Later reply."}"#.utf8)
        call.receive(try JSONDecoder().decode(CodeSpeech.Message.self, from: response))
        call.preparing = true
        await call.history(using: workspace)
        XCTAssertEqual(call.messages.map(\.id), ["saved-question", "saved-answer", "new"])
        XCTAssertEqual(call.liveOffset, 2)
    }

    @MainActor
    func testLateTranscriptUsesCallTimeAndEqualTimestampsKeepArrivalOrder() throws {
        let input = Data(#"""
        [
          {"id":"old","speaker":"assistant","text":"Earlier call.","callId":"a","at":"2026-01-01T12:01:00.000Z"},
          {"id":"a","speaker":"assistant","text":"First reply.","callId":"b","at":"2026-01-01T12:00:01.500Z"},
          {"id":"b","speaker":"assistant","text":"Second reply.","callId":"b","at":"2026-01-01T12:00:01.500Z"},
          {"id":"late","speaker":"user","text":"Question.","callId":"b","at":"2026-01-01T12:00:00.010Z"},
          {"id":"a","speaker":"assistant","text":"First reply.","callId":"b","at":"2026-01-01T12:00:01.500Z","clip":true}
        ]
        """#.utf8)
        let call = VoiceCallModel(sessionID: "test")
        for message in try JSONDecoder().decode([CodeSpeech.Message].self, from: input) {
            call.receive(message)
        }
        XCTAssertEqual(call.messages.map(\.id), ["old", "late", "a", "b"])
        XCTAssertEqual(call.messages[2].clip, true)
    }

    func testCallBoundariesKeepIndependentRepliesAndLegacyHistory() throws {
        let input = Data(#"""
        [
          {"id":"old","speaker":"assistant","text":"Code · Started."},
          {"id":"a","speaker":"assistant","text":"Started.","callId":"a","kind":"speech","clip":true},
          {"id":"b","speaker":"assistant","text":"Code ·   Started. \n","callId":"b","kind":"status"},
          {"id":"c","speaker":"assistant","text":"Started.","callId":"b","kind":"speech","clip":true},
          {"id":"d","speaker":"assistant","text":"Code · Snippet","callId":"b","kind":"speech"}
        ]
        """#.utf8)
        let messages = try JSONDecoder().decode([CodeSpeech.Message].self, from: input)
        let groups = VoiceTranscriptGroup.groups(messages[...])
        XCTAssertEqual(groups.map(\.id), ["old", "a", "b"])
        XCTAssertEqual(groups.map(\.messages.count), [1, 1, 3])
        let rows = VoiceTranscriptRow.rows(messages[...])
        XCTAssertEqual(rows.map(\.id), ["old", "a", "b", "d"])
        XCTAssertEqual(rows[2].clipID, "c")
        XCTAssertTrue(rows[2].receipt)
        XCTAssertEqual(rows.last?.text, "Code · Snippet")
    }

    func testLateRecordingMatchesEarlierStatusButNeverAcrossUserTurns() throws {
        let input = Data(#"""
        [
          {"id":"start","speaker":"assistant","text":"Code · Task started.","callId":"a","kind":"status"},
          {"id":"done","speaker":"assistant","text":"Ready for review.","callId":"a","kind":"status"},
          {"id":"late","speaker":"assistant","text":"Task  started.","callId":"a","kind":"speech","clip":true},
          {"id":"user","speaker":"user","text":"What happened?","callId":"a"},
          {"id":"reply","speaker":"assistant","text":"Ready for review.","callId":"a","kind":"speech","clip":true}
        ]
        """#.utf8)
        let messages = try JSONDecoder().decode([CodeSpeech.Message].self, from: input)
        let rows = VoiceTranscriptRow.rows(messages[...])
        XCTAssertEqual(rows.map(\.id), ["start", "done", "user", "reply"])
        XCTAssertEqual(rows.first?.clipID, "late")
        XCTAssertNil(rows[1].clipID)
        XCTAssertEqual(rows.last?.clipID, "reply")
    }

    func testSpeechMatchesOneOuterQuotePairOnlyWithinThePendingReceiptTurn() throws {
        let input = Data(#"""
        [
          {"id":"first","speaker":"assistant","text":"Started.","callId":"a","kind":"status"},
          {"id":"second","speaker":"assistant","text":"Read \"hello.js\"?","callId":"a","kind":"status"},
          {"id":"straight","speaker":"assistant","text":"\"Started.\"","callId":"a","kind":"speech","clip":true},
          {"id":"curly","speaker":"assistant","text":"“Read \"hello.js\"?”","callId":"a","kind":"speech","clip":true},
          {"id":"repeat","speaker":"assistant","text":"“Started.”","callId":"a","kind":"speech","clip":true},
          {"id":"third","speaker":"assistant","text":"Waiting","callId":"a","kind":"status"},
          {"id":"mismatch","speaker":"assistant","text":"\"Waiting”","callId":"a","kind":"speech","clip":true},
          {"id":"nested","speaker":"assistant","text":"“\"Waiting\"”","callId":"a","kind":"speech","clip":true},
          {"id":"other","speaker":"assistant","text":"“Waiting?”","callId":"a","kind":"speech","clip":true},
          {"id":"user","speaker":"user","text":"Repeat","callId":"a"},
          {"id":"later","speaker":"assistant","text":"“Waiting”","callId":"a","kind":"speech","clip":true}
        ]
        """#.utf8)
        let messages = try JSONDecoder().decode([CodeSpeech.Message].self, from: input)
        let rows = VoiceTranscriptRow.rows(messages[...])
        XCTAssertEqual(rows.map(\.id), ["first", "second", "repeat", "third", "mismatch", "nested", "other", "user", "later"])
        XCTAssertEqual(rows[0].clipID, "straight")
        XCTAssertEqual(rows[1].clipID, "curly")
        XCTAssertEqual(rows[1].text, "Read \"hello.js\"?")
        XCTAssertEqual(rows[2].text, "“Started.”")
        XCTAssertNil(rows[3].clipID)
    }

    func testOnlyExactAdjacentLegacyAssistantReceiptsMergeAndKeepClipID() throws {
        let fixture = Data(#"""
        [
          {"speaker":"assistant","id":"receipt","text":"Code · Started work."},
          {"speaker":"assistant","id":"audio","text":"Started work.","clip":true},
          {"speaker":"user","id":"user","text":"Started work.","clip":true},
          {"speaker":"assistant","id":"other","text":"Code · Started work."},
          {"speaker":"assistant","id":"different","text":"Started work!","clip":true}
        ]
        """#.utf8)
        let messages = try JSONDecoder().decode([CodeSpeech.Message].self, from: fixture)
        let rows = VoiceTranscriptRow.rows(messages[...])
        XCTAssertEqual(rows.map(\.id), ["receipt", "user", "other", "different"])
        XCTAssertEqual(rows.first?.clipID, "audio")
        XCTAssertNil(rows[1].clipID)
        XCTAssertEqual(rows.last?.clipID, "different")
        XCTAssertTrue(rows.first?.receipt == true)
    }

    @MainActor
    func testPlaybackDismissalIsScopedToTheDepartingSession() async {
        let settings = CodeSpeechSettings()
        await settings.connect(DocumentsPreview.fixtureWorkspace(voice: true), scope: nil)
        let clip = CodeSpeechSettings.Playback.clip("calendar", "saved-answer")
        let response = CodeSpeechSettings.Playback.answer("calendar", 0)
        settings.toggle(clip)
        XCTAssertEqual(settings.playback, clip)
        settings.stop(for: "previous-task")
        XCTAssertEqual(settings.playback, clip)
        settings.stop(for: "calendar")
        XCTAssertNil(settings.playback)
        settings.toggle(response)
        settings.stop(for: "previous-task")
        XCTAssertEqual(settings.playback, response)
        settings.disconnect()
        XCTAssertNil(settings.playback)
        XCTAssertNil(settings.playbackError)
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
    func testStartupMayReuseOnlyTheSameRouteAndHardwareFormat() {
        func route(rate: Double = 48_000, output: String = "speaker") -> CallAudioRoute {
            CallAudioRoute(inputs: ["mic"], outputs: [output], sampleRate: rate, inputChannels: 1,
                           outputChannels: 1, category: .playAndRecord, mode: .voiceChat)
        }
        let speaker = route()
        XCTAssertTrue(speaker.permits(.categoryChange, current: speaker))
        XCTAssertTrue(speaker.permits(.routeConfigurationChange, current: speaker))
        XCTAssertFalse(speaker.permits(.oldDeviceUnavailable, current: speaker))
        XCTAssertFalse(speaker.permits(.newDeviceAvailable, current: speaker))
        XCTAssertFalse(speaker.permits(.routeConfigurationChange, current: route(rate: 24_000)))
        XCTAssertFalse(speaker.permits(.categoryChange, current: route(output: "headphones")))
        XCTAssertFalse(speaker.permits(nil, current: speaker))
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
        input.append(Data(count: 4800), token: beforeMute)
        XCTAssertNil(try input.packet())
        let current = try XCTUnwrap(input.token)
        input.append(Data(count: 2400), token: current)
        XCTAssertNil(try input.packet())
        input.append(Data(count: 2400), token: current)
        XCTAssertEqual(try input.packet()?.count, 4800)
        input.listen(false)
        XCTAssertNil(input.token)
    }

    func testConvertSyntheticMonoDeviceFramesToPCM16() throws {
        let source = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let target = try XCTUnwrap(AVAudioFormat(
            commonFormat: .pcmFormatInt16, sampleRate: 24_000, channels: 1, interleaved: false))
        let converter = try XCTUnwrap(AVAudioConverter(from: source, to: target))
        let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: source, frameCapacity: 9600))
        input.frameLength = 9600
        input.floatChannelData?[0].initialize(repeating: 0.25, count: 9600)
        // The resampler primes its internal buffer on the first call and
        // returns the remaining frames in subsequent packets.
        var samples = Data()
        for _ in 0..<12 {
            samples.append(try XCTUnwrap(CodeCallAudio.convert(input, to: target, using: converter)))
        }
        let expected = 12 * 9600
        XCTAssertEqual(Double(samples.count), Double(expected), accuracy: 2048)
        guard samples.count > 2002 else { return XCTFail("No PCM samples") }
        let mid = samples.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 2000, as: Int16.self) }
        XCTAssertEqual(Double(mid), 8192, accuracy: 25)
    }

    @MainActor
    func testServerAccountPreferencesAndNoCredentialMaterial() async throws {
        let name = "VoiceTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let host = DocumentsPreview.fixtureWorkspace(voice: true)
        let key = try XCTUnwrap(SpeechPreferences.key(server: host.apiRoot, scope: "owner"))
        XCTAssertNotEqual(key, SpeechPreferences.key(server: host.apiRoot, scope: "other"))
        XCTAssertNotEqual(key, SpeechPreferences.key(server: "another.host", scope: "owner"))
        XCTAssertNil(SpeechPreferences.key(server: "unscoped", scope: nil))
        let settings = CodeSpeechSettings(defaults: defaults)
        await settings.connect(host, scope: "owner")
        settings.preferences.theme = .dark
        settings.preferences.read = settings.catalog?.tts.first?.choice(voice: "marin")
        settings.preferences.call = settings.catalog?.calls.first?.choice(voice: "alloy")
        settings.disconnect()
        await settings.connect(host, scope: "other")
        XCTAssertEqual(settings.preferences.theme, .system)
        await settings.connect(host, scope: "owner")
        XCTAssertEqual(settings.preferences.theme, .dark)
        XCTAssertEqual(settings.preferences.read?.voice, "marin")
        XCTAssertEqual(settings.preferences.call?.voice, "alloy")
        let stored = try XCTUnwrap(defaults.data(forKey: key))
        XCTAssertFalse(String(decoding: stored, as: UTF8.self).contains("fixture-"))
    }

    func testProviderSpecificModelsDefaultsAndPersistence() throws {
        let fixture = Data(#"""
        {
          "tts": [
            {"provider":"openai","model":"mini","label":"Mini","voices":[{"id":"sky","label":"Sky"}]},
            {"provider":"empty","model":"live","label":"Empty","voices":[]},
            {"provider":"azure","model":"mini","label":"Studio","defaultVoice":"aria",
             "voices":[{"id":"ava","label":"Ava"},{"id":"aria","label":"Aria"}]},
            {"provider":"azure","model":"hd","label":"Studio HD","voices":[{"id":"guy","label":"Guy"}]}
          ],
          "calls": [
            {"provider":"google","model":"live","label":"Native","voices":[{"id":"aoede","label":"Aoede"}]}
          ]
        }
        """#.utf8)
        let catalog = try JSONDecoder().decode(CodeSpeech.Catalog.self, from: fixture)
        let options = SpeechOptions(catalog.tts)
        XCTAssertEqual(options.providers, ["openai", "azure"])
        XCTAssertEqual(options.models(for: "azure").map(\.model), ["mini", "hd"])
        XCTAssertEqual(SpeechOptions(catalog.calls).providers, ["google"])
        var settings = SpeechPreferences()
        settings.reconcile(catalog)
        XCTAssertEqual(settings.read?.voice, "sky")
        settings.read = options.models(for: "azure").first?.choice()
        XCTAssertEqual(settings.read?.voice, "aria")
        settings.read = catalog.tts[2].choice(voice: "ava")
        let saved = try JSONEncoder().encode(settings)
        var restored = try JSONDecoder().decode(SpeechPreferences.self, from: saved)
        restored.reconcile(catalog)
        XCTAssertEqual(restored, settings)
        XCTAssertEqual(restored.read?.provider, "azure")
        XCTAssertEqual(restored.read?.voice, "ava")
        XCTAssertEqual(restored.call?.provider, "google")
        XCTAssertEqual(restored.call?.voice, "aoede")
        let remaining = SpeechOptions([catalog.tts[0], catalog.tts[3]])
        XCTAssertEqual(remaining.resolved(restored.read)?.voice, "guy")
    }

    func testProviderRemovalRequiresExplicitChoiceBeforeChangingWhereAudioGoes() throws {
        let url = try XCTUnwrap(URL(string: "https://documents.invalid/api/v1/code/speech"))
        let first = try JSONDecoder().decode(CodeSpeech.Catalog.self, from: VoicePreview.response(url: url, body: [:]))
        var preferences = SpeechPreferences()
        preferences.reconcile(first)
        XCTAssertEqual(preferences.read?.voice, "alloy")
        XCTAssertEqual(preferences.call?.voice, "marin")
        preferences.read = first.tts.first?.choice(voice: "marin")
        preferences.reconcile(first)
        XCTAssertEqual(preferences.read?.voice, "marin")
        let replacement = try JSONDecoder().decode(CodeSpeech.Catalog.self, from: Data(#"{"tts":[],"calls":[]}"#.utf8))
        preferences.reconcile(replacement)
        XCTAssertEqual(preferences.read?.voice, "marin")
        XCTAssertEqual(preferences.call?.voice, "marin")
        let other = try JSONDecoder().decode(CodeSpeech.Catalog.self, from: Data(#"""
        {
          "tts": [{"provider":"azure","model":"mini","label":"Mini","voices":[{"id":"sky","label":"Sky"}]}],
          "calls": [{"provider":"google","model":"live","label":"Native","voices":[{"id":"aoede","label":"Aoede"}]}]
        }
        """#.utf8))
        preferences.reconcile(other)
        XCTAssertEqual(preferences.read?.provider, "openai")
        XCTAssertEqual(preferences.call?.provider, "openai")
        XCTAssertNil(SpeechOptions(other.tts).model(for: try XCTUnwrap(preferences.read)))
        XCTAssertNil(SpeechOptions(other.calls).model(for: try XCTUnwrap(preferences.call)))
        preferences.reconcile(first)
        XCTAssertEqual(preferences.read?.voice, "marin")
        XCTAssertEqual(preferences.call?.voice, "marin")
    }
}
#endif
