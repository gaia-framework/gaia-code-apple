import GaiaSDK
import SwiftUI

struct SessionHistory: View {
    let item: CodeSession
    var body: some View {
        List {
            Section {
                Text(item.title).font(.headline)
                Text(item.repository + " · " + item.branch).font(.callout).foregroundStyle(.secondary)
            }
            if let turns = item.history, !turns.isEmpty {
                Section("Turns") {
                    ForEach(turns.indices, id: \.self) { index in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Turn \(index + 1)")
                                if let model = turns[index].model { Text(model) }
                            }
                            .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                            if let prompt = turns[index].prompt { Text(prompt).font(.headline) }
                            if let summary = turns[index].summary { Text(summary) }
                        }.padding(.vertical, 4).textSelection(.enabled)
                    }
                }
            } else {
                Text(item.message ?? "No completed turns yet.")
            }
        }
    }
}

@MainActor
final class SideDiscussionViewModel: ObservableObject {
    @Published var draft = ""
    @Published private(set) var messages: [CodeDiscussion.Message] = []
    @Published private(set) var busy = false
    @Published private(set) var failure: String?
    private var request: (question: String, id: UUID)?

    func reload(_ api: CodeSessionsClient, id: String) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let values = try await api.discussion(id: id)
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
        defer { busy = false }
        let key = request?.question == question ? request?.id ?? UUID() : UUID()
        request = (question, key)
        do {
            let value = try await api.ask(id: id, question: question, requestId: key)
            messages = value.messages
            draft = ""
            failure = nil
            request = nil
        } catch {
            failure = "No answer confirmed. Refresh before trying again."
        }
    }
}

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
