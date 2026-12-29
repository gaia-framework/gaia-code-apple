import GaiaSDK
import SwiftUI

extension CodeBrowserTarget {
    var symbol: String {
        switch kind {
        case "workspace": "folder"
        case "private": "globe"
        case "chrome": "macwindow"
        default: "desktopcomputer"
        }
    }

    var description: String {
        switch kind {
        case "workspace": "Run a saved page from this task."
        case "private": "Open an approved site in a private browser."
        case "chrome": "View only the tabs selected in Chrome on the host."
        default: "View a computer shared from the host."
        }
    }
}

struct BrowserDestinations: View {
    @Bindable var model: SharedBrowserModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var showingSetup = false
    @State private var refreshAfterSetup = false

    // Keep the sharing notice beside the action without covering a short or zoomed list.
    private var scrollAction: Bool {
        typeSize.isAccessibilitySize || (verticalSizeClass == .compact && model.target?.kind == "chrome")
    }

    var body: some View {
        VStack(spacing: 0) { destinations }
            .sheet(isPresented: $showingSetup, onDismiss: {
                if refreshAfterSetup {
                    refreshAfterSetup = false
                    model.reload()
                }
            }) {
                ChromeSetup {
                    refreshAfterSetup = true
                    showingSetup = false
                }
            }
    }

    @ViewBuilder private var destinations: some View {
        if model.targets.isEmpty {
            ContentUnavailableView {
                Label("No browsers available", systemImage: "globe")
            } description: {
                Text("To share a tab, set up Chrome on your paired computer. If you’ve already shared a tab or desktop, refresh the list.")
                    .frame(maxWidth: 360)
            } actions: {
                VStack(spacing: 12) {
                    setupButton
                        .buttonStyle(.borderedProminent)
                    Button("Refresh browsers", systemImage: "arrow.clockwise") { model.reload() }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("sharedBrowser.refresh")
                }
                #if os(iOS)
                .controlSize(.large)
                #endif
            }
        } else {
            #if os(macOS)
            destinationHeader
                .frame(maxWidth: 540, alignment: .leading)
                .padding(.horizontal)
                .padding(.top)
            #endif
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    #if os(iOS)
                    destinationHeader
                    #endif
                    Text(model.target?.kind == "computer"
                         ? "You’ll take control from the active run. Return control when you finish."
                         : "You start in control. Share only pages you want this task to see.")
                        .foregroundStyle(.secondary)
                    ForEach(model.targets) { target in
                        destination(target)
                    }
                    if let target = model.target, target.initialAddress != nil, model.available(target) {
                        BrowserAddress(target: target, address: $model.address)
                            .onSubmit { model.open() }
                    }
                    if scrollAction, let target = model.target { openAction(target) }
                }
                .frame(maxWidth: 540, alignment: .leading)
                .padding()
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !scrollAction, let target = model.target {
                    openAction(target)
                        .frame(maxWidth: 540)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity)
                        .background(.bar)
                        .overlay(alignment: .top) { Divider() }
                }
            }
        }
    }

    private var destinationHeader: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                heading.fixedSize()
                Spacer(minLength: 0)
                setupButton.fixedSize()
            }
            VStack(alignment: .leading, spacing: 8) {
                heading
                setupButton
            }
        }
    }

    private var heading: some View {
        HStack(spacing: 8) {
            Text(model.target?.kind == "computer" ? "Open desktop" : "Open a browser")
                .font(.title2.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Button { model.reload() } label: {
                Label("Refresh browsers", systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
                    .browserControlTarget()
            }
            .help("Refresh browsers")
            .accessibilityIdentifier("sharedBrowser.refresh")
        }
    }

    private func openAction(_ target: CodeBrowserTarget) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if target.kind == "chrome" {
                Label("Sharing continues even when Chrome is minimized. Stop here or in Chrome to end sharing.",
                      systemImage: "info.circle")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sharedBrowser.backgroundSharing")
            }
            Button { model.open() } label: {
                Text(target.kind == "computer" ? "Take desktop control" : "Open browser")
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!model.canOpen)
            .accessibilityIdentifier("sharedBrowser.start")
        }
    }

    private var setupButton: some View {
        Button("Set up Chrome", systemImage: "puzzlepiece.extension") { showingSetup = true }
            .font(.callout)
            .accessibilityIdentifier("sharedBrowser.chromeSetup")
    }

    private func destination(_ target: CodeBrowserTarget) -> some View {
        let available = model.available(target)
        let selected = available && model.choice == target.id
        return Button { model.select(target) } label: {
            HStack(spacing: 12) {
                Image(systemName: target.symbol).frame(width: 24)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: target.label).font(.headline)
                    if available {
                        Text(verbatim: target.hint.flatMap { $0.isEmpty ? nil : $0 } ?? target.description)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Finish the current turn and wait for a review snapshot to open workspace files.")
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint) }
            }
            .padding(12)
            .background(selected ? Color.accentColor.opacity(0.1) : Color.primary.opacity(0.055),
                        in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .multilineTextAlignment(.leading)
        .buttonStyle(.plain)
        .disabled(!available)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("sharedBrowser.target.\(target.id)")
    }
}

struct BrowserAddress: View {
    let target: CodeBrowserTarget
    @Binding var address: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let local = target.kind == "workspace"
            Text(local ? "Saved file" : "Web address").font(.headline)
            TextField(local ? "index.html" : "https://", text: $address)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel(local ? "Saved file" : "Web address")
                .autocorrectionDisabled()
                #if os(iOS)
                .keyboardType(local ? .default : .URL)
                .textInputAutocapitalization(.never)
                .submitLabel(.go)
                #endif
                .accessibilityIdentifier("sharedBrowser.address")
            if let origins = target.origins, !origins.isEmpty, !local {
                Menu("Allowed sites") {
                    ForEach(origins, id: \.self) { origin in
                        Button(origin) { address = origin }
                    }
                }
            }
            if !target.accepts(address) {
                Text(local ? "Enter a relative file path in the workspace." : "Enter a permitted web address.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}
