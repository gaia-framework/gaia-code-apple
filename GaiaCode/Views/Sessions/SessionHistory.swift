import GaiaCodeReview
import GaiaSDK
import SwiftUI

struct SessionHistory: View {
    let item: CodeSession
    let api: CodeSessionsClient
    let openFile: ((String) -> Void)?

    var showsControls = false

    var body: some View {
        let turns = item.history ?? []
        // Opening a long operation should keep its heading visible. New versions still follow the tail.
        ReadingTimeline(revision: item.version, keepPositionOnResize: true) {
            LazyVStack(alignment: .leading, spacing: 26) {
                ForEach(turns.indices, id: \.self) { index in
                    let turn = turns[index]
                    CodeTurnView(turn: turn, api: api, sessionID: item.id,
                                 latest: index == turns.indices.last, openFile: openFile)
                        .id(turn.activity?.id ?? "legacy-\(index)")
                }
                if (!showsControls || !item.isActive) && !turns.isEmpty { CodeState(item: item) }
                if let message = item.message, !message.isEmpty, message != turns.last?.summary,
                   !item.isActive || turns.last?.activity == nil {
                    CodeMessage(message)
                } else if turns.isEmpty {
                    CodeState(item: item)
                }
            }
            .frame(maxWidth: 780, alignment: .leading)
            .textSelection(.enabled)
            .padding()
            .frame(maxWidth: .infinity)
        }
    }
}
