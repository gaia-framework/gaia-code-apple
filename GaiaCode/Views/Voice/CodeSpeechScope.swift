import GaiaSDK
import SwiftUI

extension EnvironmentValues {
    @Entry var codeSpeech: CodeSpeechSettings?
}

struct CodeSpeechScope: ViewModifier {
    let workspace: CodeWorkspaceClient
    let catalog: CodeCapabilities?
    @State private var speech = CodeSpeechSettings()
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .environment(\.codeSpeech, speech)
            .preferredColorScheme(speech.preferences.theme.scheme)
            .task(id: catalog.map { $0.draftScope ?? "" }) {
                if let catalog, catalog.available {
                    await speech.connect(workspace, scope: catalog.draftScope)
                } else {
                    speech.disconnect()
                }
            }
            .onChange(of: phase) {
                if phase == .background {
                    speech.call?.end()
                    speech.stop()
                }
            }
            .onDisappear { speech.disconnect() }
            .alert("Playback unavailable", isPresented: Binding(
                get: { speech.playbackError != nil },
                set: { if !$0 { speech.playbackError = nil } }
            )) {
                Button("OK") { speech.playbackError = nil }
            } message: {
                Text(speech.playbackError ?? "")
            }
    }
}
