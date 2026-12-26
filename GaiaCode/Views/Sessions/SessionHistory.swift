import GaiaCodeReview
import GaiaSDK
import SwiftUI

struct SessionHistory: View {
    let item: CodeSession
    var showsControls = false

    var body: some View {
        let turns = item.history ?? []
        ReadingTimeline(revision: item.version) {
            LazyVStack(alignment: .leading, spacing: 16) {
                ForEach(turns.indices, id: \.self) { index in
                    let turn = turns[index]
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            Label("Turn \(index + 1)", systemImage: "bubble.left.and.bubble.right")
                            if let model = turn.model, !model.isEmpty {
                                Text("·").accessibilityHidden(true)
                                Text(verbatim: CodingControls.shortName(model)).help(model)
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isHeader)
                        if let prompt = turn.prompt {
                            Text(verbatim: prompt)
                                .padding(.horizontal, 14).padding(.vertical, 10)
                                .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                #if os(macOS)
                                .accessibilityElement(children: .ignore)
                                .accessibilityAddTraits(.isStaticText)
                                #endif
                                .accessibilityLabel(Text("You: \(prompt)"))
                        }
                        CodeClarifications(turn: turn)
                        if let summary = turn.summary {
                            CodeMessage(summary)
                                .accessibilityElement(children: .contain)
                                .accessibilityLabel("GAIA")
                        }
                        Divider()
                    }
                }
                if !showsControls || !item.isActive { CodeState(item: item) }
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
