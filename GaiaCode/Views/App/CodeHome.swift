import GaiaSDK
import SwiftUI

struct CodeHome: View {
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
