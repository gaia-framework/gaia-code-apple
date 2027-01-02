import GaiaSDK
import SwiftUI

struct ReconnectView: View {
    let trust: TrustedPairing
    let openOffline: () -> Void
    let openTemporary: () -> Void
    @Environment(\.scenePhase) private var phase
    @State private var confirm = false

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(.gaiaMark).resizable().frame(width: 70, height: 70).accessibilityHidden(true)
                content
                if trust.state != .loading && trust.state != .deleting {
                    if trust.state != .removed && !trust.deletionFailed {
                        Button(trust.state == .pending ? "I approved this device" : "Reconnect") { trust.reconnect() }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("pairing.resume")
                    }
                    if trust.saved != nil {
                        Button("Sign out and forget this device", role: .destructive) { confirm = true }
                    }
                    if trust.state != .removed {
                        Button("Pair temporarily", action: openTemporary)
                    }
                    Button("Open offline review", action: openOffline)
                }
            }
            .frame(maxWidth: 470)
            .multilineTextAlignment(.center)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .controlSize(.large)
        .confirmationDialog("Remove access on this device?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Sign out and forget", role: .destructive) { Task { await trust.forget() } }
        }
    }

    @ViewBuilder private var content: some View {
        switch trust.state {
        case .pending:
            Text("Approve in GAIA Assistant").font(.title2.bold())
            if phase == .active, let entry = trust.saved, let pending = entry.pending {
                Text(verbatim: entry.label).font(.headline)
                Text(verbatim: entry.endpoint.absoluteString).font(.callout.monospaced())
                Text("Open Code → Paired devices. Approve only if these six digits match.")
                Text(verbatim: pending.verificationCode).font(.largeTitle.monospacedDigit()).privacySensitive()
                    .accessibilityIdentifier("pairing.verificationCode")
                if let expiry = pending.expiration { Text("Approve by \(expiry.formatted())") }
            }
        case .idle:
            Text("Reconnect to refresh your tasks.")
        case .offline:
            Text("Offline").font(.title.bold())
            Text("We’ll retry briefly while this window is active. Your saved device and protected drafts are still here.")
        case .locked:
            Text("Unlock to reconnect").font(.title.bold())
        case .removed:
            Text("Device access ended. Pair again with a new code.")
            Button("Continue") { trust.dismissRemoval() }
        case .storage:
            Text(trust.deletionFailed
                 ? "Couldn’t remove the saved key. Unlock this device and try signing out again."
                 : "Keychain access is unavailable. Check this app’s signing and unlock your device.")
        case .unavailable:
            Text("This server isn’t allowing trusted access. Check its policy or remove this device.")
        case .deleting: ProgressView("Signing out…")
        default: ProgressView("Reconnecting to GAIA…")
        }
    }
}
