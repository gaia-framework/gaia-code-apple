import GaiaSDK
import SwiftUI

struct CodeHome: View {
    @Environment(\.codeLink) private var link
    @Environment(\.dismissCodeLink) private var dismissLink
    @Environment(\.scenePhase) private var phase
    @State private var window = UUID()
    @State private var offline = false
    private let trust = TrustedPairing.shared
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
            } else if let active = trust.workspace, !offline {
                SessionBrowser(workspace: active, renew: { trust.reconnect() }, disconnected: { _ in /* TrustedPairing owns the reconnect or disconnected state. */ })
                    .id(trust.generation)
                    .safeAreaInset(edge: .top) {
                        if trust.verificationRequired {
                            VStack {
                                Text("Open Paired devices in GAIA Assistant and choose Verify again. Then reconnect and review the action before submitting.")
                                Button("Reconnect after verification") { trust.reconnect() }
                            }
                            .padding()
                        }
                    }
            } else if trust.state != .disconnected && !offline {
                ReconnectView(trust: trust, openOffline: { offline = true }, openTemporary: { pairing = true })
            } else {
                Workbench(openingOffline: { offline = true }, onPair: { pairing = true })
                    .safeAreaInset(edge: .top) {
                        if offline && trust.state != .disconnected {
                            Button("Return to paired device and close offline reviews") { offline = false }
                                .padding()
                        }
                    }
                    .safeAreaInset(edge: .top) {
                        if link != nil {
                            VStack(alignment: .leading, spacing: 8) {
                                Label("Pair to open this session", systemImage: "link").font(.headline)
                                Text("Pair with the server that owns the session. GAIA checks access before opening it.")
                                    .font(.callout).foregroundStyle(.secondary)
                                Button("Dismiss") { dismissLink?() }
                            }
                            .padding()
                            .frame(maxWidth: 500, alignment: .leading)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                            .padding()
                        }
                    }
            }
        }
        .onChange(of: phase == .active && workspace == nil && !offline, initial: true) { _, active in
            if active { trust.activate(window) } else { trust.deactivate(window) }
        }
        .onDisappear { trust.deactivate(window) }
        .onChange(of: trust.state) {
            if trust.state == .pending && pairing { offline = false; pairing = false }
        }
        .safeAreaInset(edge: .bottom) {
            if trust.removalPending {
                VStack {
                    Text("Signed out here. Remote removal is pending. You can also remove this device in GAIA Assistant.")
                    Button("Retry removal") { Task { await trust.deliverRemovals() } }
                }.font(.footnote).padding()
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
