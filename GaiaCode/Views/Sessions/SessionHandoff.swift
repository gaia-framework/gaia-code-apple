import GaiaSDK
import SwiftUI

struct SessionLinkRequest: Identifiable, Equatable {
    let id = UUID()
    let session: String
}

extension EnvironmentValues {
    @Entry var codeLink: SessionLinkRequest?
    @Entry var dismissCodeLink: @MainActor () -> Void = {}
}

/// Keep the lookup key in the receiving window only. A URL never supplies a server or credentials.
struct SessionHandoff: ViewModifier {
    @State private var request: SessionLinkRequest?
    @State private var invalid = false

    func body(content: Content) -> some View {
        content
            .environment(\.codeLink, request)
            .environment(\.dismissCodeLink) { request = nil }
            .onOpenURL { url in
                guard let link = CodeHandoff(nativeURL: url) else {
                    request = nil
                    invalid = true
                    return
                }
                invalid = false
                request = SessionLinkRequest(session: link.id)
            }
            .alert("Invalid session link", isPresented: $invalid) {
                Button("OK") { invalid = false }
            } message: {
                Text("Ask the sender for a new link or use Open shared session with the session ID.")
            }
    }
}
