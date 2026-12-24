import GaiaSDK
import SwiftUI

struct SideDiscussion: View {
    let api: CodeSessionsClient
    let id: String
    @ObservedObject var model: SideDiscussionViewModel

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Ask about this session without changing the checkout.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.reload(api, id: id) } }
                    .labelStyle(.iconOnly).disabled(model.busy)
            }
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(model.messages.indices, id: \.self) { index in
                            Text(model.messages[index].question).padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                            Text(model.messages[index].answer).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Color.clear.frame(height: 1).id("end")
                    }.textSelection(.enabled)
                }
                .onChange(of: model.messages.count) { reader.scrollTo("end", anchor: .bottom) }
            }
            if let failure = model.failure { Text(failure).foregroundStyle(.secondary) }
            HStack {
                TextField("Ask about these changes", text: $model.draft, axis: .vertical)
                    .lineLimit(1...5).textFieldStyle(.roundedBorder).disabled(model.busy)
                if model.busy { ProgressView().controlSize(.small) }
                else {
                    Button("Ask", systemImage: "arrow.up.circle.fill") { Task { await model.ask(api, id: id) } }
                        .labelStyle(.iconOnly).keyboardShortcut(.return, modifiers: .command)
                        .disabled(model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }.padding().task { await model.reload(api, id: id) }
    }
}
