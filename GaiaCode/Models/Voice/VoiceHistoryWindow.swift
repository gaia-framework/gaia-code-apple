import GaiaSDK

/// A server page can split one conversation. Retain the neighboring page so
/// each transcript joins across the boundary without loading the whole archive.
struct VoiceHistoryWindow {
    let messages: [CodeSpeech.Message]
    let before: String?
    let after: String?

    static let pageSize = CodeSpeech.HistoryPage.limit
    private static let capacity = 2 * pageSize

    init(messages: [CodeSpeech.Message], before: String?, after: String? = nil) {
        self.messages = messages
        self.before = before
        self.after = after
    }

    init(extending window: Self, with page: CodeSpeech.HistoryPage, earlier: Bool) throws {
        let received = page.messages
        guard !received.isEmpty, received.count <= Self.pageSize else {
            throw NetworkError.invalidResponse
        }

        let available = Self.capacity - received.count
        let trimsOppositeEdge = window.messages.count > available
        if earlier {
            messages = received + window.messages.prefix(available)
            before = page.before
            after = trimsOppositeEdge ? messages.last?.id : window.after
        } else {
            messages = window.messages.suffix(available) + received
            before = trimsOppositeEdge ? messages.first?.id : window.before
            after = page.after
        }
        guard Set(messages.map(\.id)).count == messages.count else {
            throw NetworkError.invalidResponse
        }
    }
}
