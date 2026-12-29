#if DEBUG
import GaiaSDK
import XCTest
@testable import GaiaCode

final class CallEnduranceTests: XCTestCase {
    private func message(_ index: Int, clipped: Bool = false) throws -> CodeSpeech.Message {
        let json = """
            {"id":"\(index)","callId":"live","text":"Line \(index)","speaker":"assistant","clip":\(clipped)}
            """
        return try JSONDecoder().decode(CodeSpeech.Message.self, from: Data(json.utf8))
    }

    @MainActor
    func testAcknowledgedMessagesRollForwardWithoutMovingAnOpenArchive() throws {
        let call = VoiceCallModel(sessionID: "calendar", preparing: false)
        for index in 0...240 {
            call.receive(try message(index))
            call.compactSavedMessages()
        }
        XCTAssertEqual(call.messages.count, 160)
        XCTAssertTrue(call.hasEarlier)
        XCTAssertFalse(call.hasLater)

        call.historyExpanded = true
        let selected = call.savedRows.map(\.id)
        for index in 241..<10_000 {
            call.receive(try message(index))
            call.compactSavedMessages()
        }

        XCTAssertEqual(call.savedRows.map(\.id), selected)
        XCTAssertTrue(call.hasLater)
        XCTAssertLessThanOrEqual(call.messages.count, 3 * VoiceHistoryWindow.pageSize)
        let originalCount = call.messages.count
        call.receive(try message(9999, clipped: true))
        XCTAssertEqual(call.messages.count, originalCount)
        XCTAssertEqual(call.messages.last?.clip, true)

        call.historyExpanded = false
        XCTAssertFalse(call.hasLater)
        XCTAssertNotEqual(call.savedRows.first?.id, selected.first)
        let live = call.messages.dropFirst(call.liveOffset)
        XCTAssertEqual(live.last?.id, "9999")
        XCTAssertEqual(VoiceTranscriptRow.rows(live).count, live.count)
    }

    @MainActor
    func testHandoffRetriesOnlyTheExistingFrameAndLeavesNewAudioQueued() async throws {
        let input = VoiceInput()
        input.listen(true)
        let token = try XCTUnwrap(input.token)
        let first = Data(repeating: 1, count: 4_800)
        let next = Data(repeating: 2, count: 4_800)
        input.append(first, token: token)
        let frame = try VoiceFrameDelivery(input: input, text: nil, muted: false)
        input.append(next, token: token)

        var attempts = 0
        var pauses = [Duration]()
        let result = try await frame.deliver { frame in
            attempts += 1
            XCTAssertEqual(frame.pcm, first)
            if attempts == 1 { throw URLError(.notConnectedToInternet) }
            if attempts == 2 { throw NetworkError.httpError(statusCode: 503, message: nil) }
            return "ack"
        } retry: { pauses.append($0) }

        XCTAssertEqual(result, "ack")
        XCTAssertEqual(pauses, [.milliseconds(120), .milliseconds(420)])
        XCTAssertEqual(try input.packet(), next)
    }

    @MainActor
    func testLiveTimeoutRetainsNewSpeechThroughRetryAndLimitsTheLastAttempt() async throws {
        let input = VoiceInput()
        input.listen(true)
        let token = try XCTUnwrap(input.token)
        let original = Data(repeating: 1, count: 4800)
        input.append(original, token: token)
        let start = ContinuousClock.now
        let frame = try VoiceFrameDelivery(input: input, text: nil, muted: false, now: start)
        var now = start
        var attempts = 0
        var queued = Data()
        func capture(_ milliseconds: Int, value: UInt8) {
            let bytes = Data(repeating: value, count: milliseconds * 48)
            input.append(bytes, token: token)
            queued.append(bytes)
            now += .milliseconds(milliseconds)
        }

        let ack = try await frame.deliver { frame in
            attempts += 1
            XCTAssertEqual(frame.pcm, original)
            XCTAssertEqual(frame.attemptDeadline(now: now), now + .milliseconds(1500))
            capture(1500, value: UInt8(attempts + 1))
            if attempts == 1 { throw URLError(.timedOut) }
            return true
        } retry: { delay in
            XCTAssertEqual(delay, .milliseconds(120))
            capture(120, value: 4)
        }
        XCTAssertTrue(ack)
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(frame.attemptDeadline(now: now), start + .milliseconds(3500))
        XCTAssertEqual(input.token, token)
        var recovered = Data()
        while let packet = try input.packet() { recovered.append(packet) }
        XCTAssertEqual(recovered, queued)
    }

    @MainActor
    func testHangupDuringBackoffAndExpiredFramesDoNotSendAgain() async throws {
        let input = VoiceInput()
        let expired = try VoiceFrameDelivery(input: input, text: nil, muted: true, now: .now - .seconds(4))
        XCTAssertThrowsError(try expired.check()) { XCTAssertEqual($0 as? CallAudioError, .slowConnection) }
        input.listen(true)
        input.append(Data(count: 4800), token: try XCTUnwrap(input.token))
        let frame = try VoiceFrameDelivery(input: input, text: nil, muted: false)
        var attempts = 0
        do {
            try await frame.deliver { _ in
                attempts += 1
                throw URLError(.networkConnectionLost)
            } retry: { _ in
                input.revoke()
            }
            XCTFail("Hangup must cancel pending retries")
        } catch is CancellationError {
            XCTAssertEqual(attempts, 1)
        }
    }

    func testOnlyTransportLossAndCaptureBacklogDrainThePreviousReply() {
        XCTAssertTrue(VoiceFrameDelivery.shouldFinishPlayback(after: URLError(.timedOut)))
        XCTAssertTrue(VoiceFrameDelivery.shouldFinishPlayback(after: NetworkError.httpError(statusCode: 503, message: nil)))
        XCTAssertTrue(VoiceFrameDelivery.shouldFinishPlayback(after: CallAudioError.slowConnection))
        XCTAssertFalse(VoiceFrameDelivery.shouldFinishPlayback(after: CancellationError()))
        XCTAssertFalse(VoiceFrameDelivery.shouldFinishPlayback(after: URLError(.cancelled)))
        XCTAssertFalse(VoiceFrameDelivery.shouldFinishPlayback(after: CallAudioError.interrupted))
        XCTAssertFalse(VoiceFrameDelivery.shouldFinishPlayback(after: NetworkError.missingBearerToken))
    }

    @MainActor
    func testMuteDuringCredentialRenewalContinuesWithAnEmptyPoll() async throws {
        let input = VoiceInput()
        input.listen(true)
        input.append(Data(repeating: 1, count: 4_800), token: try XCTUnwrap(input.token))
        let next = Data(repeating: 2, count: 4_800)
        let start = ContinuousClock.now
        let frame = try VoiceFrameDelivery(input: input, text: nil, muted: false, now: start)
        var attempts = 0
        var uploads = 0

        let result = try await frame.deliver { candidate in
            attempts += 1
            if attempts == 1 {
                input.listen(false)
                input.listen(true)
                input.append(next, token: try XCTUnwrap(input.token))
            }

            try candidate.beforeUpload()
            uploads += 1
            XCTAssertNil(candidate.pcm)
            XCTAssertNil(candidate.text)
            XCTAssertEqual(candidate.attemptDeadline(now: start + .seconds(3)), start + .milliseconds(3500))
            return "ack"
        } retry: { _ in XCTFail("An unsent frame does not require transport recovery") }

        XCTAssertEqual(result, "ack")
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(uploads, 1)
        XCTAssertEqual(try input.packet(), next)
    }

    @MainActor
    func testMuteCannotReplaceAnUploadAfterAmbiguousDelivery() async throws {
        let input = VoiceInput()
        input.listen(true)
        input.append(Data(repeating: 1, count: 4_800), token: try XCTUnwrap(input.token))
        let frame = try VoiceFrameDelivery(input: input, text: nil, muted: false)
        var attempts = 0
        var uploads = 0

        do {
            try await frame.deliver { candidate in
                attempts += 1
                if attempts == 2 { input.listen(false) }
                try candidate.beforeUpload()
                uploads += 1
                throw URLError(.networkConnectionLost)
            } retry: { pause in
                XCTAssertGreaterThan(pause, .zero)
            }
            XCTFail("An acknowledged frame might already own this sequence")
        } catch CallAudioError.interrupted {
            XCTAssertEqual(attempts, 2)
            XCTAssertEqual(uploads, 1)
        }
    }

    @MainActor
    func testMuteWhileReconnectingPermanentlyInvalidatesThePendingPCM() async throws {
        let input = VoiceInput()
        input.listen(true)
        input.append(Data(count: 4_800), token: try XCTUnwrap(input.token))
        let frame = try VoiceFrameDelivery(input: input, text: nil, muted: false)

        var attempts = 0
        do {
            try await frame.deliver { _ in
                attempts += 1
                throw URLError(.networkConnectionLost)
            } retry: { _ in
                input.listen(false)
                input.listen(true)
            }
            XCTFail("Muted samples must not be replayed")
        } catch CallAudioError.interrupted {
            XCTAssertEqual(attempts, 1)
        }
    }

    @MainActor
    func testRejectionAndTransientFailuresHaveDistinctRetryBudgets() async throws {
        let frame = try VoiceFrameDelivery(input: VoiceInput(), text: "Code status", muted: true)
        let cases: [(Error, Int)] = [
            (NetworkError.missingBearerToken, 1),
            (NetworkError.httpError(statusCode: 403, message: nil), 1),
            (NetworkError.httpError(statusCode: 409, message: nil), 1),
            (NetworkError.httpError(statusCode: 410, message: nil), 1),
            (NetworkError.httpError(statusCode: 429, message: nil), 1),
            (URLError(.serverCertificateUntrusted), 1),
            (URLError(.timedOut), 2),
            (URLError(.networkConnectionLost), 4),
        ]

        for (failure, expected) in cases {
            var attempts = 0
            do {
                try await frame.deliver { _ in
                    attempts += 1
                    throw failure
                } retry: { pause in
                    XCTAssertGreaterThan(pause, .zero)
                }
                XCTFail("Exhaustion must surface the original error")
            } catch {
                XCTAssertEqual(attempts, expected)
            }
        }
    }
}
#endif
