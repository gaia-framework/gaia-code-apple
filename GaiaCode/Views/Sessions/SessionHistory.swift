import GaiaCodeReview
import GaiaSDK
import SwiftUI

struct SessionHistory: View {
    let item: CodeSession
    let api: CodeSessionsClient
    let openFile: ((String) -> Void)?

    var showsControls = false
    var insert: ((String) -> Void)?
    @Environment(\.codeSpeech) private var speech

    private var call: VoiceCallModel? {
        guard let call = speech?.call, call.sessionID == item.id else { return nil }
        return call
    }

    private struct Revision: Equatable {
        let version: Int
        let voiceCount: Int
        let expanded: Bool
        let callBusy: Bool
    }

    private func reader(_ index: Int) -> CodeAnswerReader? {
        guard let speech, speech.readingChoice != nil, speech.call?.busy != true else { return nil }
        let source = CodeSpeechSettings.Playback.answer(item.id, index)
        return CodeAnswerReader(reading: speech.playback == source) { speech.toggle(source) }
    }

    var body: some View {
        let turns = item.history ?? []
        // Opening a long operation should keep its heading visible. New versions still follow the tail.
        // Ending a call adds replay and draft actions underneath each line.
        // Follow that change only if the reader was already at the end.
        let revision = Revision(version: item.version, voiceCount: call?.messages.count ?? 0,
                                expanded: call?.historyExpanded ?? false, callBusy: call?.busy == true)
        ReadingTimeline(revision: revision, keepPositionOnResize: true) {
            VStack(alignment: .leading, spacing: 20) {
                // Don't estimate the active turn's height. A diff arriving after the spinner
                // changes the estimate and can move the disclosure behind the navigation bar.
                if turns.count > 1 {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        ForEach(turns.indices.dropLast(), id: \.self) { index in
                            let turn = turns[index]
                            CodeTurnView(turn: turn, api: api, sessionID: item.id,
                                         latest: false, reader: reader(index), openFile: openFile)
                                .id(turn.activity?.id ?? "legacy-\(index)")
                        }
                    }
                }
                if let latest = turns.last {
                    CodeTurnView(turn: latest, api: api, sessionID: item.id,
                                 reader: reader(turns.count - 1), openFile: openFile)
                        .id(latest.activity?.id ?? "latest")
                }
                if let message = item.message, !message.isEmpty, message != turns.last?.summary,
                   !item.isActive || turns.last?.activity == nil {
                    CodeMessage(message)
                } else if turns.isEmpty && !item.isActive {
                    Text("No messages yet.").foregroundStyle(.secondary)
                }
                if !showsControls || !item.isActive { CodeState(item: item) }
                if let call, let speech {
                    VoiceTranscript(call: call, speech: speech, insert: insert)
                }
            }
            .frame(maxWidth: 780, alignment: .leading)
            .textSelection(.enabled)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .onDisappear { speech?.stop(for: item.id) }
    }
}
