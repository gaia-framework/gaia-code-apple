import SwiftUI

/// The same entry points are available on a new window and after disconnecting.
struct WelcomeView: View {
    let onPair: () -> Void
    let openReview: () -> Void

    @ScaledMetric(relativeTo: .body) private var actionWidth: CGFloat = 268

    var body: some View {
        GeometryReader { viewport in
            ScrollView {
                VStack(spacing: 28) {
                    VStack(spacing: 12) {
                        Image(.gaiaMark)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 96, height: 96)
                            .accessibilityHidden(true)
                        Text("GAIA Code")
                            .font(.largeTitle.bold())
                            .accessibilityAddTraits(.isHeader)
                        Text("Pair with GAIA to work on repositories, or open a saved review on this device.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: 340)
                    }
                    .multilineTextAlignment(.center)

                    VStack(spacing: 12) {
                        Button(action: onPair) {
                            Label("Pair with GAIA", systemImage: "link")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        Button(action: openReview) {
                            Label("Open offline review", systemImage: "folder")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .keyboardShortcut("o")
                        .accessibilityHint("Opens a session JSON file without uploading it.")
                    }
                    .controlSize(.large)
                    .frame(maxWidth: min(max(actionWidth, 268), 440))
                }
                .padding(24)
                .frame(maxWidth: .infinity, minHeight: viewport.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}
