import SwiftUI

/// Guidance for the desktop user. Opening this sheet never grants tab access.
struct ChromeSetup: View {
    let refresh: () -> Void
    @Environment(\.dismiss) private var dismiss
    #if os(macOS)
    @State private var showingInstallation = false
    #endif

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 10) {
                        step("desktopcomputer", "On your Mac or PC",
                             "Use the Chrome profile where your tabs are already open.")
                        installSteps.padding(.leading, 36)
                    }
                    step("square.on.square", "Share tabs manually",
                         "Open an approved page and click GAIA Code · Share this tab in Chrome. "
                         + "Repeat for each tab on the same site in the same window before connecting. "
                         + "Adding tabs to a group alone doesn’t share them.")
                    step("arrow.clockwise", "Connect here",
                         "Refresh the list, choose your desktop and open the browser. "
                         + "When the agent has control, look for the arrow on the extension badge.")
                    step("at", "Or connect from chat",
                         "If your server allows it, enable Connect from chat in the desktop extension. "
                         + "Send @chrome \"tab title\" followed by your request to give the agent control "
                         + "of a matching approved tab for one turn.")
                    Label("Sharing continues in the background. Stop here or click the extension in a shared tab to end it.",
                          systemImage: "hand.raised")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 520, alignment: .leading)
                .padding(20)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button(action: refresh) {
                    Text("Refresh browsers").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("sharedBrowser.refreshBrowsers")
                .padding()
                .background(.bar)
            }
            .navigationTitle("Chrome setup")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, idealWidth: 470, minHeight: 360, idealHeight: 460)
        #endif
    }

    @ViewBuilder private var installSteps: some View {
        #if os(macOS)
        // Offer the entire row as a target, including the label.
        Button { showingInstallation.toggle() } label: {
            HStack {
                Image(systemName: showingInstallation ? "chevron.down" : "chevron.forward")
                    .font(.caption.weight(.semibold))
                    .frame(width: 12)
                    .accessibilityHidden(true)
                Text("Install the extension")
            }
            .foregroundStyle(.tint)
            .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("sharedBrowser.chromeInstall")
        .accessibilityValue(showingInstallation ? "Expanded" : "Collapsed")
        if showingInstallation {
            installation
        }
        #else
        DisclosureGroup("Install the extension") {
            installation
        }
        .accessibilityIdentifier("sharedBrowser.chromeInstall")
        #endif
    }

    private var installation: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Open chrome://extensions in desktop Chrome. Turn on Developer mode and choose Load unpacked.")
            Text("Select this folder from a trusted GAIA Framework checkout.")
            Text(verbatim: "apps/local-agent/browser/extension")
                .font(.callout.monospaced())
                .accessibilityIdentifier("sharedBrowser.extensionFolder")
            Text("Ask your administrator to register the desktop bridge with the extension ID and enable approved sites.")
        }
        .font(.callout)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 8)
    }

    private func step(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.tint)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
