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
    var code: (() -> Void)? = nil

    private struct TimelineState: Equatable {
        let count: Int
        let waiting: Bool
    }

    var body: some View {
        VStack(spacing: focusMode ? 4 : 10) {
            if model.messages.isEmpty && !model.sending && model.unconfirmedDraft == nil {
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
                ReadingTimeline(revision: TimelineState(count: model.messages.count, waiting: model.sending)) {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(model.messages.indices, id: \.self) { index in
                            DiscussionExchange(question: model.messages[index].question, answer: model.messages[index].answer,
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
                            DiscussionQuestion(question: pending)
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
        .padding(.horizontal)
        .padding(.top, focusMode ? 2 : 8)
        .padding(.bottom, focusMode ? 6 : 12)
        .frame(maxWidth: 820)
        .onChange(of: active) { if !active { focused = false } }
        .task(id: active) { if active { await model.reload(api, id: id) } }
    }
}

private struct DiscussionQuestion: View {
    let question: String

    var body: some View {
        Text(verbatim: question)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
            .frame(maxWidth: .infinity, alignment: .trailing)
            #if os(macOS)
            // Keep the sender label on its own element. AppKit can recurse
            // resolving a custom label on a selectable text view after an append.
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isStaticText)
            #endif
            .accessibilityLabel(Text("You: \(question)"))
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
            DiscussionQuestion(question: question)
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
