#if DEBUG
import Foundation

/// Private, local UI automation fixture. Neither microphone input nor network is required.
enum VoicePreview {
    static func response(url: URL, body: [String: Any], finalizedCall: String? = nil) throws -> Data {
        let result: [String: Any]
        switch url.lastPathComponent {
        case "speech":
            let voices = [["id": "alloy", "label": "Alloy"], ["id": "marin", "label": "Marin"]]
            var read: [[String: Any]] = [[
                "provider": "openai", "model": "mini", "label": "GPT-4o mini TTS",
                "voices": voices, "defaultVoice": "alloy"
            ]]
            var calls: [[String: Any]] = [[
                "provider": "openai", "model": "realtime", "label": "GPT Realtime",
                "textInput": !CommandLine.arguments.contains("--fixture-audio-only"),
                "voices": voices, "defaultVoice": "marin"
            ]]
            if CommandLine.arguments.contains("--fixture-providers") {
                read.append([
                    "provider": "azure", "model": "mini", "label": "Studio",
                    "voices": [["id": "ava", "label": "Ava"]]
                ])
                read.append([
                    "provider": "azure", "model": "hd", "label": "Studio HD",
                    "voices": [["id": "aria", "label": "Aria"], ["id": "guy", "label": "Guy"]]
                ])
                calls.append([
                    "provider": "google", "model": "native", "label": "Native Audio",
                    "voices": [["id": "aoede", "label": "Aoede"]], "textInput": true
                ])
            }
            result = ["account": "Calendar QA", "tts": read, "calls": calls]
        case "read", "replay":
            guard body["sessionId"] as? String == "calendar" else { throw URLError(.badServerResponse) }
            let reading = url.lastPathComponent == "read"
            if reading {
                guard body["turn"] as? Int == 0, let part = body["part"] as? Int, (0...1).contains(part) else {
                    throw URLError(.badServerResponse)
                }
            } else {
                guard let id = body["id"] as? String, id == "saved-answer" || id.hasPrefix("answer-")
                else { throw URLError(.badServerResponse) }
            }
            result = ["audio": silence.base64EncodedString(), "mimeType": "audio/wav", "parts": reading ? 2 : 1]
        case "history":
            var latest: [[String: Any]] = [
                ["id": "saved-question", "callId": "saved-call", "text": "What changed in the calendar?", "speaker": "user",
                 "at": "2026-12-24T09:41:00.000Z"],
                ["id": "saved-answer", "callId": "saved-call", "text": "Meetings now use the local day. All twelve calendar tests passed.",
                 "speaker": "assistant", "clip": true, "at": "2026-12-24T09:41:02.000Z"]
            ]
            if let finalizedCall {
                latest.append(["id": "answer-final", "callId": finalizedCall, "speaker": "assistant",
                               "text": "Final calendar recording.", "clip": true, "at": "2026-12-25T10:43:11.000Z"])
            }
            if CommandLine.arguments.contains("--fixture-long-call") {
                result = try history(url, latest: latest)
            } else {
                result = ["messages": latest]
            }
        case "start":
            guard body["delegate"] as? Bool == true, body["model"] as? String == "realtime"
            else { throw URLError(.badServerResponse) }
            if let options = body["newTask"] as? [String: Any] {
                guard body["sessionId"] == nil, options["model"] as? String == "Standard",
                      options["targetId"] as? String != nil else { throw URLError(.badServerResponse) }
                result = ["id": "local-new"]
            } else {
                guard body["sessionId"] as? String == "calendar" else { throw URLError(.badServerResponse) }
                result = ["id": "local-call"]
            }
        case "exchange":
            guard let sequence = body["sequence"] as? Int, let call = body["id"] as? String,
                  ["local-call", "local-new"].contains(call),
                  body["pcm"] == nil else { throw URLError(.badServerResponse) }
            var events: [[String: Any]] = []
            if sequence == 1 {
                events.append(["type": "transcript", "id": "greeting", "speaker": "assistant",
                               "text": "Which test would you like to discuss?"])
            }
            if let text = body["text"] as? String {
                events.append(["type": "transcript", "id": "user-\(sequence)", "speaker": "user", "text": text])
                let reply = "The new regression test covers events near midnight."
                events.append(["type": "transcript", "id": "receipt-\(sequence)", "speaker": "assistant",
                               "text": "Code · " + reply, "clip": false])
                events.append(["type": "transcript", "id": "answer-\(sequence)", "speaker": "assistant",
                               "text": reply, "clip": true])
            }
            for index in events.indices {
                events[index]["callId"] = call
                events[index]["at"] = "2026-12-25T10:43:10.000Z"
            }
            if call == "local-new", let text = body["text"] as? String, text.hasPrefix("Code task,") {
                result = ["ready": true, "closed": false, "sessionId": "calendar", "events": events]
            } else {
                result = ["ready": true, "closed": false, "events": events]
            }
        case "stop":
            result = ["closed": true]
        default: throw URLError(.unsupportedURL)
        }
        return try JSONSerialization.data(withJSONObject: result)
    }

    /// An earlier conversation straddles the boundary of an 80-message page.
    private static func history(_ url: URL, latest: [[String: Any]]) throws -> [String: Any] {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let cursor = query.first { $0.name == "before" }?.value
        guard cursor == nil || cursor == "part-6" else { throw URLError(.badServerResponse) }
        let range = cursor == nil ? 6..<84 : 0..<6
        let older: [[String: Any]] = range.map { index in
            ["id": "part-\(index)", "callId": "older-call", "speaker": index.isMultiple(of: 2) ? "user" : "assistant",
             "text": "Calendar review, part \(index + 1).",
             "at": String(format: "2026-12-23T08:%02d:%02d.000Z", index / 60, index % 60)]
        }
        if cursor != nil { return ["messages": older, "after": "part-5"] }
        return ["messages": older + latest, "before": "part-6"]
    }

    /// A short silent WAV exercises AVAudioPlayer without audible speaker output.
    static let silence: Data = {
        let length: UInt32 = 24_000 * 2 * 4
        var data = Data()
        func write<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: "RIFF".utf8)
        write(length + 36)
        data.append(contentsOf: "WAVEfmt ".utf8)
        write(UInt32(16))
        write(UInt16(1))
        write(UInt16(1))
        write(UInt32(24_000))
        write(UInt32(48_000))
        write(UInt16(2))
        write(UInt16(16))
        data.append(contentsOf: "data".utf8)
        write(length)
        data.append(Data(count: Int(length)))
        return data
    }()
}
#endif
