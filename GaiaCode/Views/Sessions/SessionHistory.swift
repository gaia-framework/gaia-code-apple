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
            VStack(alignment: .leading, spacing: 20) {
                // Don't estimate the active turn's height. A diff arriving after the spinner
                // changes the estimate and can move the disclosure behind the navigation bar.
                if turns.count > 1 {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        ForEach(turns.indices.dropLast(), id: \.self) { index in
                            let turn = turns[index]
                            CodeTurnView(turn: turn, api: api, sessionID: item.id,
                                         latest: false, openFile: openFile)
                                .id(turn.activity?.id ?? "legacy-\(index)")
                        }
                    }
                }
                if let latest = turns.last {
                    CodeTurnView(turn: latest, api: api, sessionID: item.id, openFile: openFile)
                        .id(latest.activity?.id ?? "latest")
                }
                if let message = item.message, !message.isEmpty, message != turns.last?.summary,
                   !item.isActive || turns.last?.activity == nil {
                    CodeMessage(message)
                } else if turns.isEmpty && !item.isActive {
                    Text("No messages yet.").foregroundStyle(.secondary)
                }
                if !showsControls || !item.isActive { CodeState(item: item) }
            }
            .frame(maxWidth: 780, alignment: .leading)
            .textSelection(.enabled)
            .padding()
            .frame(maxWidth: .infinity)
        }
    }
}
