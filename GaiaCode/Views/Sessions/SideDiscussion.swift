import GaiaCodeReview
import GaiaSDK
import SwiftUI

struct SideDiscussion: View {
    let api: CodeSessionsClient
    let id: String
    let model: SideDiscussionViewModel
    let active: Bool
    @FocusState.Binding var focused: Bool
    let focusMode: Bool
    var openFile: ((String) -> Void)?
    var code: (() -> Void)? = nil

    private struct TimelineState: Equatable {
        let count: Int
        let waiting: Bool
    }

    var body: some View {
        let messages = model.messages
        VStack(spacing: focusMode ? 4 : 10) {
            if messages.isEmpty && !model.sending && model.unconfirmedDraft == nil {
                if model.busy {
                    ProgressView("Loading discussion…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.failure == nil {
                    ContentUnavailableView("Ask about this session", systemImage: "bubble.left.and.text.bubble.right",
                        description: Text("Questions here won’t change files or interrupt the agent."))
                } else {
                    Spacer()
                }
            } else {
                ReadingTimeline(revision: TimelineState(count: messages.count, waiting: model.sending)) {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(messages.indices, id: \.self) { index in
                            DiscussionExchange(question: messages[index].question, answer: messages[index].answer,
                                               openFile: openFile)
                        }
                        if let unconfirmed = model.unconfirmedDraft {
                            VStack(alignment: .leading, spacing: 8) {
                                Label("Unconfirmed text", systemImage: "exclamationmark.bubble")
                                    .font(.headline)
                                Text(verbatim: unconfirmed)
                                HStack {
                                    Button("Add to draft", action: model.appendUnconfirmedDraft)
                                    Button("Dismiss", action: model.dismissUnconfirmedDraft)
                                }
                                .buttonStyle(.bordered)
                            }
                            .padding(12)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
                        }
                        if let pending = model.pendingQuestion {
                            CodeUserMessage(question: pending)
                                .accessibilityHint("Waiting for an answer")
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
            DiscussionComposer(api: api, id: id, model: model, active: active, focused: $focused,
                               focusMode: focusMode, code: code)
        }
        .padding(.horizontal)
        .padding(.top, focusMode ? 2 : 8)
        .padding(.bottom, focusMode ? 6 : 12)
        .frame(maxWidth: 820)
        .onChange(of: active) { if !active { focused = false } }
        .task(id: active) { if active { await model.reload(api, id: id) } }
    }
}

// Typing updates only the composer. The timeline observes message and request changes.
private struct DiscussionComposer: View {
    let api: CodeSessionsClient
    let id: String
    @Bindable var model: SideDiscussionViewModel
    let active: Bool
    @FocusState.Binding var focused: Bool
    let focusMode: Bool
    let code: (() -> Void)?

    var body: some View {
        MessageComposer(draft: $model.draft, focused: $focused, active: active, compact: focusMode,
                        intent: .ask, canSend: active && model.canAsk, submit: {
            Task { await model.ask(api, id: id) }
        }) {
            if model.busy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(model.sending ? "Asking…" : "Refreshing…").lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                .font(.callout).foregroundStyle(.secondary).padding(.leading, 10)
            } else {
                ComposerMode(asking: true, switchMode: code)
            }
            Spacer(minLength: 0)
            Button {
                Task { await model.reload(api, id: id) }
            } label: {
                Label("Refresh discussion", systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    #if os(iOS)
                    .frame(width: 44, height: 44)
                    #else
                    .frame(width: 30, height: 30)
                    #endif
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Refresh discussion")
            .disabled(model.busy)
            .accessibilityIdentifier("discussion.refresh")
        }
    }
}

struct DiscussionExchange: View {
    let question: String
    let answer: String
    var openFile: ((String) -> Void)?
    @State private var links: (answer: String, paths: [String])?

    // The client only offers paths within this checkout. Links in a response
    // never navigate, download attachments, or cause reads without a tap.
    nonisolated static func fileReferences(in message: String) -> [String] {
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
            CodeUserMessage(question: question)
            CodeMessage(answer)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("GAIA")
            if let openFile, let links, links.answer == answer, !links.paths.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(links.paths.map(FilePath.init)) { reference in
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
            guard openFile != nil, links?.answer != answer, answer.utf8.count <= 32_768,
                  answer.contains("](") else { return }
            let worker = Task.detached(priority: .userInitiated) { [answer] in Self.fileReferences(in: answer) }
            let paths = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            if !Task.isCancelled { links = (answer, paths) }
        }
    }
}
