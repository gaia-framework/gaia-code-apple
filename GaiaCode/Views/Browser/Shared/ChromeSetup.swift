import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Guidance for the desktop user. Opening this sheet never grants tab access.
struct ChromeSetup: View {
    let refresh: () -> Void
    @Environment(\.dismiss) private var dismiss
    #if os(iOS)
    @State private var copied = false
    #endif

    static func listing(for id: String?) -> URL? {
        let allowed = UInt8(ascii: "a")...UInt8(ascii: "p")
        guard let id, id.utf8.count == 32, id.utf8.allSatisfy(allowed.contains) else { return nil }
        var store = URLComponents()
        store.scheme = "https"
        store.host = "chromewebstore.google.com"
        return store.url?.appending(component: "detail").appending(component: id)
    }

    private var listing: URL? {
        Self.listing(for: Bundle.main.object(forInfoDictionaryKey: "GAIACodeChromeExtensionID") as? String)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 10) {
                        step("desktopcomputer", "On your paired Mac or PC",
                             "Use the Chrome profile where your tabs are already open.")
                        installation.padding(.leading, 36)
                    }
                    step("text.bubble", "Connect from chat",
                         "If available, enable Connect from chat in the extension. In a task, try "
                         + "“Use my open YouTube tab and summarize it” or “@chrome youtube.com Summarize this page”. "
                         + "Your desktop matches one tab for this turn. Chrome may ask for permission.")
                    step("list.bullet", "List open tabs",
                         "“List my open Chrome tabs” or @chrome tabs shares eligible tab titles and sites with your model.")
                    step("square.on.square", "Or share tabs manually",
                         "If prompted, enable Toolbar sharing in Chrome access. "
                         + "Open an approved page and click the GAIA Code extension in Chrome. "
                         + "Repeat for each tab on the same site in the same window before connecting. "
                         + "Adding tabs to a group alone doesn’t share them.")
                    step("arrow.clockwise", "Open shared tabs",
                         "Refresh the list, choose your desktop and open the browser. "
                         + "When the agent has control, look for the arrow on the extension badge.")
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

    private var installation: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sharing sends sites, tab titles, screenshots, controls and page text, including off-screen text, "
                 + "to GAIA Code. Your model may receive this data and it may be saved with the run.")
            if let listing {
                #if os(macOS)
                Link("Open Chrome Web Store", destination: listing)
                    .accessibilityIdentifier("sharedBrowser.chromeInstall")
                #else
                Button {
                    UIPasteboard.general.string = listing.absoluteString
                    copied = true
                } label: {
                    Label(copied ? "Link copied" : "Copy Chrome Web Store link",
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("sharedBrowser.chromeInstall")
                #endif
                Text("Open the link in Chrome on your paired computer. Choose Add to Chrome and review the permissions before confirming.")
            } else {
                Text("Open chrome://extensions in desktop Chrome. Turn on Developer mode and choose Load unpacked.")
                Text("For toolbar sharing only, run the browser:build step in the Framework guide and select the generated folder.")
                Text(verbatim: "apps/local-agent/dist/browser/extension")
                    .font(.callout.monospaced())
                    .accessibilityIdentifier("sharedBrowser.extensionFolder")
                Text("For Connect from chat, prepare a separate folder using apps/local-agent/docs/chrome.md.")
            }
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
