import GaiaSDK

/// A contiguous range preserves transcript order even for imported or
/// partially migrated history. Older entries have no call boundary.
struct VoiceTranscriptGroup: Identifiable {
    let id: String
    let messages: ArraySlice<CodeSpeech.Message>

    static func groups(_ messages: ArraySlice<CodeSpeech.Message>) -> [Self] {
        var groups: [Self] = []
        var remaining = messages
        while let first = remaining.first {
            let group = remaining.prefix { $0.callId == first.callId }
            groups.append(Self(id: first.id, messages: group))
            remaining = remaining.dropFirst(group.count)
        }
        return groups
    }
}

/// A status can arrive while the provider is still voicing the last one.
/// Match its echo once, within this call and user turn. Legacy records
/// have no call boundary, so only pair adjacent lines in older history.
struct VoiceTranscriptRow: Identifiable {
    private static let prefix = "Code · "
    let id: String
    let callID: String?
    let text: String
    let speaker: String
    let at: String?
    private(set) var receipt: Bool
    private(set) var clipID: String?
    private var paired = false

    init(_ message: CodeSpeech.Message) {
        id = message.id
        callID = message.callId
        speaker = message.speaker
        at = message.at
        let prefixed = message.text.hasPrefix(Self.prefix)
        let legacyReceipt = message.kind == nil && message.clip != true && prefixed
        receipt = message.speaker == "assistant" && (message.kind == "status" || legacyReceipt)
        text = receipt && prefixed ? String(message.text.dropFirst(Self.prefix.count)) : message.text
        clipID = message.speaker == "assistant" && message.clip == true ? message.id : nil
    }

    static func rows(_ messages: ArraySlice<CodeSpeech.Message>) -> [Self] {
        var rows = [Self]()
        var pending = [String: Int]()
        for message in messages {
            let row = Self(message)
            if row.callID == nil || rows.last?.callID != row.callID || row.speaker != "assistant" {
                pending.removeAll(keepingCapacity: true)
            }
            guard row.speaker == "assistant" else {
                rows.append(row)
                continue
            }
            let key = row.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let earlier = row.receipt ? nil : pending.removeValue(forKey: key)
            if let index = earlier ?? rows.indices.last, !rows[index].paired,
               rows[index].callID == row.callID, rows[index].speaker == "assistant",
               rows[index].clipID == nil || row.clipID == nil, row.receipt != rows[index].receipt,
               rows[index].text.split(whereSeparator: \.isWhitespace).joined(separator: " ") == key {
                rows[index].receipt = true
                rows[index].clipID = rows[index].clipID ?? row.clipID
                rows[index].paired = true
            } else {
                if row.receipt, row.callID != nil, row.clipID == nil {
                    pending[key] = rows.count
                }
                rows.append(row)
            }
        }
        return rows
    }
}
