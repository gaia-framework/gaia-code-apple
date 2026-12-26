import GaiaCodeReview
import GaiaSDK
import SwiftUI

struct SideDiscussion: View {
    let api: CodeSessionsClient
    let id: String
    @ObservedObject var model: SideDiscussionViewModel
    let active: Bool
    @FocusState.Binding var focused: Bool
    let focusMode: Bool
    var openFile: ((String) -> Void)?

    private var dismissKeyboard: some View {
        Button("Hide keyboard", systemImage: "keyboard.chevron.compact.down") { focused = false }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
    }

    var body: some View {
        VStack(spacing: focusMode ? 4 : 12) {
            if !focusMode {
                HStack {
                    Label("Read-only discussion", systemImage: "text.bubble")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    if model.busy { ProgressView().controlSize(.small) }
                    #if os(iOS)
                    if focused { dismissKeyboard }
                    #endif
                    Button("Refresh discussion", systemImage: "arrow.clockwise") {
                        Task { await model.reload(api, id: id) }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.bordered)
                    .help("Refresh discussion")
                    .disabled(model.busy)
                }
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
                            DiscussionExchange(question: model.messages[index].question, answer: model.messages[index].answer,
                                               openFile: openFile)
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
                if focusMode { dismissKeyboard }
                TextField("Ask about these changes", text: $model.draft, axis: .vertical)
                    .lineLimit(1...(focusMode ? 2 : 6))
                    #if os(iOS)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .frame(minHeight: 46)
                    .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20))
                    .contentShape(Rectangle())
                    .onTapGesture { focused = true }
                    #else
                    .textFieldStyle(.roundedBorder)
                    #endif
                    .accessibilityIdentifier("session.question")
                    .focused($focused)
                    .disabled(model.sending)
                Button("Ask", systemImage: "arrow.up") {
                    Task { await model.ask(api, id: id) }
                }
                .labelStyle(.iconOnly)
                .help("Ask about these changes")
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                #if os(iOS)
                .buttonBorderShape(.circle)
                #endif
                .disabled(model.busy || model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            #if os(iOS)
            .controlSize(.large)
            #endif
        }
        .padding(.horizontal)
        .padding(.vertical, focusMode ? 6 : nil)
        .frame(maxWidth: 820)
        .onChange(of: active) { if !active { focused = false } }
        .task(id: active) { if active { await model.reload(api, id: id) } }
    }
}

struct DiscussionExchange: View {
    let question: String
    let answer: String
    var openFile: ((String) -> Void)?
    @State private var references: [String] = []

    // The client only offers paths within this checkout. Links in a response
    // never navigate, download attachments, or cause reads without a tap.
    static func fileReferences(in message: String) -> [String] {
        guard message.utf8.count <= 32_768, message.contains("]("),
              let parsed = try? AttributedString(markdown: message) else { return [] }
        var paths: [String] = []
        for run in parsed.runs {
            guard let url = run.link, url.scheme == nil, url.host == nil, url.query == nil,
                  let decoded = url.relativeString.split(separator: "#", maxSplits: 1,
                      omittingEmptySubsequences: false).first?.removingPercentEncoding else { continue }
            let path = decoded.hasPrefix("./") ? String(decoded.dropFirst(2)) : decoded
            guard CodeDebugger.validPath(path), !path.contains("%"),
                  DocumentFormat(path) != .source, !paths.contains(where: { $0.utf8.elementsEqual(path.utf8) }) else { continue }
            paths.append(path)
            if paths.count == 8 { break }
        }
        return paths
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(verbatim: question)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityLabel(Text("You: \(question)"))
            CodeMessage(answer)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("GAIA")
            if let openFile, !references.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(references.map(FilePath.init)) { reference in
                        let path = reference.value
                        Button { openFile(path) } label: {
                            Label {
                                Text(verbatim: path).lineLimit(2).truncationMode(.middle)
                            } icon: { Image(systemName: DocumentFormat(path).icon) }
                            .font(.callout)
                            #if os(iOS)
                            .frame(minHeight: 44)
                            #endif
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Open \(path)")
                        .accessibilityIdentifier("discussion.file.\(path)")
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .task(id: openFile == nil ? nil : answer) {
            references = openFile == nil ? [] : Self.fileReferences(in: answer)
        }
    }
}
