import Combine
import Foundation
import GaiaSDK

@MainActor
final class SideDiscussionViewModel: ObservableObject {
    @Published var draft = ""
    @Published private(set) var messages: [CodeDiscussion.Message] = []
    @Published private(set) var busy = false
    @Published private(set) var failure: String?
    @Published private(set) var sending = false
    private var request: (question: String, id: UUID)?

    func reload(_ api: CodeSessionsClient, id: String) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let values = try await api.discussion(id: id)
            guard !Task.isCancelled else { return }
            messages = values.messages
            failure = nil
        } catch {
            if !Task.isCancelled { failure = "Unable to load this discussion." }
        }
    }

    func ask(_ api: CodeSessionsClient, id: String) async {
        let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !question.isEmpty else { return }
        busy = true
        sending = true
        defer {
            busy = false
            sending = false
        }
        let key = request?.question == question ? request?.id ?? UUID() : UUID()
        request = (question, key)
        do {
            let value = try await api.ask(id: id, question: question, requestId: key)
            messages = value.messages
            if draft.trimmingCharacters(in: .whitespacesAndNewlines) == question { draft = "" }
            failure = nil
            request = nil
        } catch {
            failure = "No answer confirmed. Refresh before trying again."
        }
    }
}
