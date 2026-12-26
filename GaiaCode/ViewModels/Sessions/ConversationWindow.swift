import Foundation
import GaiaSDK
import Observation

/// Pages use absolute session offsets. A long conversation retains the current
/// page and its neighbors; returning to the end uses the latest session detail.
@MainActor @Observable
final class ConversationWindow {
    enum Direction { case older, newer, beginning }

    struct Slice {
        let start: Int
        let turns: [CodeSession.Turn]
        var end: Int { start + turns.count }
    }

    struct Jump: Equatable {
        let id = UUID()
        let turn: Int?
        let alignTop: Bool
    }

    private(set) var loading: Direction?
    private(set) var failedDirection: Direction?
    var failure: String? {
        switch failedDirection {
        case .older: "Couldn’t load earlier messages."
        case .newer: "Couldn’t load newer messages."
        case .beginning: "Couldn’t load the first message."
        case nil: nil
        }
    }
    private(set) var jump: Jump?
    private var retained: Slice?
    @ObservationIgnored private var request = UUID()

    private static let limit = 120
    private static let pageSize = 40

    func visible(in session: CodeSession) -> Slice {
        let turns = session.history ?? []
        let tail = Slice(start: session.firstTurnIndex + max(0, turns.count - Self.pageSize),
                         turns: Array(turns.suffix(Self.pageSize)))
        guard let retained, retained.end <= session.turnCount else { return tail }
        // A live request may update the final summary in place. Replace
        // overlapping values without changing indices or disclosure identity.
        guard retained.end >= tail.start, tail.end > retained.start else { return retained }
        // Keep the reader’s page when a growing tail would push the oldest
        // turns out. Still refresh the overlapping portion of the live answer.
        let start = max(retained.start, tail.start)
        let end = tail.end - retained.start <= Self.limit ? tail.end : retained.end
        guard start < end else { return retained }
        var refreshed = retained.turns
        refreshed.replaceSubrange((start - retained.start)..<(min(end, retained.end) - retained.start),
                              with: tail.turns[(start - tail.start)..<(end - tail.start)])
        return Slice(start: retained.start, turns: refreshed)
    }

    func latest() {
        cancel()
        retained = nil
        failedDirection = nil
        jump = Jump(turn: nil, alignTop: false)
    }

    func dismissFailure() {
        failedDirection = nil
    }

    func cancel() {
        request = UUID()
        loading = nil
    }

    func move(
        _ direction: Direction, in session: CodeSession,
        load: (_ before: Int?, _ start: Int?) async throws -> CodeSession.HistoryPage
    ) async {
        guard loading == nil else { return }
        let current = visible(in: session)
        let forward = direction == .newer
        guard forward ? current.end < session.turnCount : current.start > 0 else { return }
        let token = UUID()
        request = token
        loading = direction
        failedDirection = nil
        defer { if request == token { loading = nil } }
        let from = direction == .beginning ? 0 : (forward ? current.end : max(0, current.start - Self.pageSize))
        let to = from + min(Self.pageSize, (forward || direction == .beginning ? session.turnCount : current.start) - from)
        do {
            let page: Slice
            if let turns = session.history, from >= session.firstTurnIndex,
               to <= session.firstTurnIndex + turns.count {
                // Legacy server with the entire conversation in one response.
                let lower = from - session.firstTurnIndex
                page = Slice(start: from, turns: Array(turns[lower..<(to - session.firstTurnIndex)]))
            } else {
                let response = try await load(direction == .older ? current.start : nil,
                                              direction == .older ? nil : from)
                try Task.checkCancellation()
                guard request == token else { return }
                page = Slice(start: response.historyStart, turns: response.history)
            }
            guard !page.turns.isEmpty, page.turns.count <= Self.pageSize,
                  direction == .older ? page.end == current.start : page.start == from else {
                throw NetworkError.invalidResponse
            }
            switch direction {
            case .beginning:
                retained = page
                jump = Jump(turn: 0, alignTop: true)
            case .older:
                retained = Slice(start: page.start,
                                 turns: page.turns + current.turns.prefix(Self.limit - page.turns.count))
                jump = Jump(turn: current.start, alignTop: true)
            case .newer:
                let kept = current.turns.suffix(Self.limit - page.turns.count)
                retained = Slice(start: current.end - kept.count, turns: kept + page.turns)
                jump = Jump(turn: current.end - 1, alignTop: false)
            }
        } catch {
            if request == token && !Task.isCancelled {
                failedDirection = direction
            }
        }
    }
}
