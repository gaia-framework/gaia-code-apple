#if DEBUG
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
        let workspace = try DocumentsPreview.fixtureWorkspace(voice: true)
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
    func testHangupAddsTheFinalClipAndUpdatesExistingRowsWithoutLosingLiveText() throws {
        let call = VoiceCallModel(sessionID: "calendar")
        let decoder = JSONDecoder()
        let live = Data(#"""
        [
          {"id":"first","speaker":"assistant","callId":"a","text":"First.","at":"2026-01-01T12:00:01.000Z"},
          {"id":"pending","speaker":"user","callId":"a","text":"Continue.","at":"2026-01-01T12:00:02.000Z"}
        ]
        """#.utf8)
        for row in try decoder.decode([CodeSpeech.Message].self, from: live) { call.receive(row) }
        let saved = Data(#"""
        {"messages":[
          {"id":"first","speaker":"assistant","callId":"a","text":"First.","clip":true,"at":"2026-01-01T12:00:01.000Z"},
          {"id":"final","speaker":"assistant","callId":"a","text":"Final.","clip":true,"at":"2026-01-01T12:00:03.000Z"}
        ]}
        """#.utf8)
        let page = try decoder.decode(CodeSpeech.HistoryPage.self, from: saved)
        call.reconcileSavedTail(page)
        call.reconcileSavedTail(page)
        XCTAssertEqual(call.liveOffset, 3)
        XCTAssertEqual(call.savedRows.map(\.id), ["first", "pending", "final"])
        XCTAssertEqual(VoiceTranscriptRow.rows(call.savedRows).compactMap(\.clipID), ["first", "final"])
        XCTAssertFalse(call.hasEarlier)
    }

    @MainActor
    func testHangupMovesThePageBoundaryWithoutMovingAnOpenReader() throws {
        let call = VoiceCallModel(sessionID: "calendar")
        let rows = (0...80).map { ["id": String($0), "text": "Line \($0)", "speaker": "assistant"] }
        let data = try JSONSerialization.data(withJSONObject: ["messages": rows])
        let messages = try JSONDecoder().decode(CodeSpeech.HistoryPage.self, from: data).messages
        for row in messages.dropLast() { call.receive(row) }
        call.historyExpanded = true
        let saved = try JSONSerialization.data(withJSONObject: ["messages": Array(rows.dropFirst()), "before": "1"])
        call.reconcileSavedTail(try JSONDecoder().decode(CodeSpeech.HistoryPage.self, from: saved))
        XCTAssertEqual(call.savedRows.map(\.id), messages.dropLast().map(\.id))
        XCTAssertTrue(call.hasLater)
        XCTAssertFalse(call.hasEarlier)
        call.historyExpanded = false
        XCTAssertEqual(call.savedRows.map(\.id), messages.dropFirst().map(\.id))
        XCTAssertTrue(call.hasEarlier)
        XCTAssertFalse(call.hasLater)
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

    @MainActor
    func testMixedTimestampPrecisionOrdersByInstantAndKeepsTiesStable() throws {
        let input = Data(#"""
        [
          {"id":"first","speaker":"user","text":"Question.","at":"2026-01-01T12:00:00Z"},
          {"id":"last","speaker":"assistant","text":"Answer.","at":"2026-01-01T12:00:00.200Z"},
          {"id":"tie","speaker":"user","text":"Correction.","at":"2026-01-01T12:00:00.000Z"}
        ]
        """#.utf8)
        let call = VoiceCallModel(sessionID: "test")
        for message in try JSONDecoder().decode([CodeSpeech.Message].self, from: input) {
            call.receive(message)
        }

        XCTAssertEqual(call.messages.map(\.id), ["first", "tie", "last"])
        XCTAssertNil(VoiceTimestamp.date("unknown"))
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
    func testPlaybackDismissalIsScopedToTheDepartingSession() async throws {
        let settings = CodeSpeechSettings()
        try await settings.connect(DocumentsPreview.fixtureWorkspace(voice: true), scope: nil)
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

    @MainActor
    func testPagingVoiceHistoryStopsOnlyItsOwnRecording() async throws {
        let settings = CodeSpeechSettings()
        let workspace = try DocumentsPreview.fixtureWorkspace(voice: true)
        await settings.connect(workspace, scope: nil)
        defer { settings.disconnect() }
        let call = VoiceCallModel(sessionID: "calendar", preparing: false)
        await call.history(using: workspace)
        let answer = CodeSpeechSettings.Playback.answer("calendar", 0)
        settings.toggle(answer)
        settings.stopTranscript(for: call.sessionID, messages: call.savedRows)
        XCTAssertEqual(settings.playback, answer)

        let clip = CodeSpeechSettings.Playback.clip("calendar", "saved-answer")
        settings.toggle(clip)
        settings.stopTranscript(for: "other", messages: call.savedRows)
        settings.stopTranscript(for: call.sessionID, messages: call.savedRows.prefix(1))
        XCTAssertEqual(settings.playback, clip)
        settings.stopTranscript(for: call.sessionID, messages: call.savedRows)
        XCTAssertNil(settings.playback)
    }

    @MainActor
    func testAnswerEvictionStopsOnlyTheMissingTurnInTheCurrentSession() async throws {
        let settings = CodeSpeechSettings()
        try await settings.connect(DocumentsPreview.fixtureWorkspace(voice: true), scope: nil)
        let answer = CodeSpeechSettings.Playback.answer("calendar", 99960)
        settings.toggle(answer)
        settings.stopEvictedAnswer(for: "calendar", visibleTurns: 99960..<100000)
        settings.stopEvictedAnswer(for: "calendar", visibleTurns: 99880..<100000)
        settings.stopEvictedAnswer(for: "other", visibleTurns: 99840..<99960)
        XCTAssertEqual(settings.playback, answer)

        settings.stopEvictedAnswer(for: "calendar", visibleTurns: 99840..<99960)
        XCTAssertNil(settings.playback)
        settings.toggle(answer)
        settings.stopEvictedAnswer(for: "calendar", visibleTurns: 99961..<100001)
        XCTAssertNil(settings.playback)

        let clip = CodeSpeechSettings.Playback.clip("calendar", "saved-answer")
        settings.toggle(clip)
        settings.stopEvictedAnswer(for: "calendar", visibleTurns: 99961..<100001)
        XCTAssertEqual(settings.playback, clip)
        settings.disconnect()
        XCTAssertNil(settings.playbackError)
    }

    @MainActor
    func testServerAccountPreferencesAndNoCredentialMaterial() async throws {
        let name = "VoiceTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let host = try DocumentsPreview.fixtureWorkspace(voice: true)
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
        let server = FixtureServer(host: "documents.invalid")
        let url = try XCTUnwrap(URL(string: server.endpoint)).appending(path: "code/speech")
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
