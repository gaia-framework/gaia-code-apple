import GaiaCodeReview
import GaiaSDK
import SwiftUI

struct SessionHistory: View {
    let item: CodeSession

    var body: some View {
        let turns = item.history ?? []
        ReadingTimeline(revision: turns.count) {
            LazyVStack(alignment: .leading, spacing: 16) {
                ForEach(turns.indices, id: \.self) { index in
                    let turn = turns[index]
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Turn \(index + 1)", systemImage: "bubble.left.and.bubble.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityAddTraits(.isHeader)
                        if let prompt = turn.prompt {
                            Text(verbatim: prompt)
                                .padding(.horizontal, 14).padding(.vertical, 10)
                                .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .accessibilityLabel(Text("You: \(prompt)"))
                        }
                        if let summary = turn.summary {
                            Label(turn.model.map { "GAIA · \($0)" } ?? "GAIA", systemImage: "sparkles")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.secondary)
                            CodeMessage(summary)
                        }
                        Divider()
                    }
                }
                CodeState(item: item)
                if let message = item.message, message != turns.last?.summary {
                    CodeMessage(message)
                } else if turns.isEmpty {
                    Text("No completed turns yet.").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 780, alignment: .leading)
            .textSelection(.enabled)
            .padding()
        }
    }
}
