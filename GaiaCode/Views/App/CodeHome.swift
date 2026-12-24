import GaiaSDK
import SwiftUI

struct CodeHome: View {
    @State private var workspace: CodeWorkspaceClient?
    @State private var pairing = false
    @State private var logoutUnconfirmed = false

    var body: some View {
        Group {
            if let workspace {
                SessionBrowser(workspace: workspace, renew: {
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
            PairingForm {
                workspace = $0
                pairing = false
            }
        }
        .alert("Disconnected on this device", isPresented: $logoutUnconfirmed) {
            Button("OK") {}
        } message: {
            Text("GAIA couldn’t confirm server revocation. Access may remain valid until expiration.")
        }
    }
}
