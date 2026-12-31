import GaiaSDK
import SwiftUI

struct CodeHome: View {
    @Environment(\.codeLink) private var link
    @Environment(\.dismissCodeLink) private var dismissLink
    @State private var workspace: CodeWorkspaceClient?
    @State private var pairing = false
    @State private var reconnectAddress = ""
    @State private var logoutUnconfirmed = false

    var body: some View {
        Group {
            if let workspace {
                SessionBrowser(workspace: workspace, renew: {
                    reconnectAddress = workspace.apiRoot
                    self.workspace = nil
                    pairing = true
                }) { revoked in
                    self.workspace = nil
                    logoutUnconfirmed = !revoked
                }
            } else {
                Workbench { pairing = true }
                    .safeAreaInset(edge: .top) {
                        if link != nil {
                            VStack(alignment: .leading, spacing: 8) {
                                Label("Pair to open this session", systemImage: "link").font(.headline)
                                Text("Pair with the server that owns the session. GAIA checks access before opening it.")
                                    .font(.callout).foregroundStyle(.secondary)
                                Button("Dismiss", action: dismissLink)
                            }
                            .padding()
                            .frame(maxWidth: 500, alignment: .leading)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                            .padding()
                        }
                    }
            }
        }
        .sheet(isPresented: $pairing) {
            PairingForm(address: reconnectAddress) {
                workspace = $0
                reconnectAddress = ""
                pairing = false
            }
        }
        .alert("Disconnected on this device", isPresented: $logoutUnconfirmed) {
            Button("OK") { logoutUnconfirmed = false }
        } message: {
            Text("GAIA couldn’t confirm server revocation. Access may remain valid until expiration.")
        }
    }
}
