import GaiaCodeReview
import GaiaSDK
import SwiftUI

struct SideDiscussion: View {
    let api: CodeSessionsClient
    let id: String
    @ObservedObject var model: SideDiscussionViewModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Label("Read-only discussion", systemImage: "text.bubble")
                    .font(.subheadline.weight(.medium))
                Spacer()
                if model.busy { ProgressView().controlSize(.small) }
                #if os(iOS)
                if focused {
                    Button("Hide keyboard", systemImage: "keyboard.chevron.compact.down") { focused = false }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.bordered)
                }
                #endif
                Button("Refresh discussion", systemImage: "arrow.clockwise") {
                    Task { await model.reload(api, id: id) }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.bordered)
                .help("Refresh discussion")
                .disabled(model.busy)
            }
            if model.messages.isEmpty {
                if model.busy {
                    Spacer()
                } else if model.failure == nil {
                    ContentUnavailableView("Ask about this session", systemImage: "bubble.left.and.text.bubble.right",
                        description: Text("Questions here won’t change files or interrupt the agent."))
                } else {
                    Spacer()
                }
            } else {
                ReadingTimeline(revision: model.messages.count) {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(model.messages.indices, id: \.self) { index in
                            DiscussionExchange(question: model.messages[index].question, answer: model.messages[index].answer)
                        }
                    }
                    .textSelection(.enabled)
                    .padding(.vertical, 8)
                }
            }
            if let failure = model.failure {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Ask about these changes", text: $model.draft, axis: .vertical)
                    .lineLimit(1...6)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .disabled(model.sending)
                Button("Ask", systemImage: "arrow.up") {
                    Task { await model.ask(api, id: id) }
                }
                .labelStyle(.iconOnly)
                .help("Ask about these changes")
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(model.busy || model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            #if os(iOS)
            .controlSize(.large)
            #endif
        }
        .padding()
        .frame(maxWidth: 820)
        .task { await model.reload(api, id: id) }
    }
}

struct DiscussionExchange: View {
    let question: String
    let answer: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: question)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityLabel(Text("You: \(question)"))
            Label("GAIA", systemImage: "sparkles")
                .font(.subheadline.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            CodeMessage(answer)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 6)
    }
}
