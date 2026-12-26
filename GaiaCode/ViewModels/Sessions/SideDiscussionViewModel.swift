import Combine
import Foundation
import GaiaSDK

protocol SideDiscussionClient: Sendable {
    func discussion(id: String) async throws -> CodeDiscussion
    func ask(id: String, question: String, requestId: UUID) async throws -> CodeDiscussion
}

extension CodeSessionsClient: SideDiscussionClient {}

@MainActor
final class SideDiscussionViewModel: ObservableObject {
    @Published var draft = ""
    @Published private(set) var messages: [CodeDiscussion.Message] = []
    @Published private(set) var busy = false
    @Published private(set) var failure: String?
    @Published private(set) var pendingQuestion: String?
    @Published private(set) var unconfirmedDraft: String?
    var sending: Bool { pendingQuestion != nil }

    private var activeRead: UUID?
    private var request: (session: String, question: String, id: UUID)?
    private var question: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    var canAsk: Bool { !busy && !question.isEmpty }

    /// Explicit recovery when the user already started another draft.
    func appendUnconfirmedDraft() {
        guard let unconfirmedDraft else { return }
        draft += (draft.isEmpty ? "" : "\n\n") + unconfirmedDraft
        self.unconfirmedDraft = nil
    }

    func dismissUnconfirmedDraft() {
        unconfirmedDraft = nil
    }

    func reload(_ api: any SideDiscussionClient, id: String) async {
        // Re-entering a tab can start a fresh read before the cancelled one
        // returns. Only the current read may publish or end the busy state.
        guard !sending, !Task.isCancelled else { return }
        let token = UUID()
        activeRead = token
        busy = true
        defer {
            if activeRead == token {
                activeRead = nil
                busy = false
            }
        }
        do {
            let values = try await api.discussion(id: id)
            guard activeRead == token, !Task.isCancelled else { return }
            messages = values.messages
            failure = nil
        } catch {
            guard activeRead == token, !Task.isCancelled else { return }
            failure = "Unable to load this discussion."
        }
    }

    func ask(_ api: any SideDiscussionClient, id: String) async {
        let submitted = question
        guard !sending, !submitted.isEmpty, !Task.isCancelled else { return }
        // A refresh may have started between the button tap and this task.
        // Its older snapshot must never overwrite the answer.
        activeRead = nil
        let original = draft
        busy = true
        pendingQuestion = submitted
        draft = ""
        failure = nil
        defer {
            pendingQuestion = nil
            busy = false
        }

        let key: UUID
        if let request, request.session.utf8.elementsEqual(id.utf8),
           request.question.utf8.elementsEqual(submitted.utf8) {
            key = request.id
        } else {
            key = UUID()
            request = (id, submitted, key)
        }
        do {
            let value = try await api.ask(id: id, question: submitted, requestId: key)
            messages = value.messages
            request = nil
        } catch {
            // Never overwrite a follow-up, even if the request timed out after
            // reaching the server. Keep the exact text available for recovery.
            if draft.isEmpty {
                draft = original
            } else if !original.utf8.elementsEqual(draft.utf8) {
                unconfirmedDraft = [unconfirmedDraft, original].compactMap { $0 }.joined(separator: "\n\n")
            }
            failure = "No answer confirmed. Refresh before trying again."
        }
    }
}
