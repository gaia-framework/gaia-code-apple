import GaiaSDK
import SwiftUI

extension View {
    /// Use a full touch target on iPhone and iPad without stretching Mac toolbar items.
    func browserControlTarget() -> some View {
        #if os(iOS)
        frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        #else
        contentShape(Rectangle())
        #endif
    }
}

enum BrowserSheet: String, Identifiable {
    case navigate = "Open address"
    case newTab = "New tab"
    case activity = "Browser activity"

    var id: String { rawValue }
}

struct BrowserNavigation: View {
    let page: CodeBrowserSession
    let model: SharedBrowserModel
    let panel: (BrowserSheet) -> Void

    var body: some View {
        if !page.tabs.isEmpty && (page.tabs.count > 1 || page.allows("newTab")) {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(page.tabs) { tab in
                            HStack(spacing: 2) {
                                Button {
                                    if !tab.active { model.perform(.selectTab(tab.id)) }
                                } label: {
                                    HStack(spacing: 5) {
                                        if tab.active && !page.human {
                                            Image(systemName: "cursorarrow")
                                                .foregroundStyle(.tint)
                                                .accessibilityHidden(true)
                                        }
                                        Text(verbatim: tab.title.isEmpty ? "Untitled" : tab.title)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 10)
                                    .frame(maxWidth: 190, minHeight: 38)
                                    .browserControlTarget()
                                }
                                .accessibilityAddTraits(tab.active ? .isSelected : [])
                                .accessibilityValue(tab.active && !page.human ? "Agent has control" : "")
                                .help(tab.title)
                                .disabled(!model.permits("selectTab") && !tab.active)
                                .accessibilityIdentifier("sharedBrowser.tab.\(tab.id)")
                                if page.allows("closeTab") && page.tabs.count > 1 {
                                    icon("Close \(tab.title.isEmpty ? "tab" : tab.title)", "xmark",
                                         op: "closeTab", id: "closeTab.\(tab.id)") {
                                        model.perform(.closeTab(tab.id))
                                    }
                                }
                            }
                            .background(tab.active ? Color.accentColor.opacity(0.15) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 9))
                            .id(tab.id)
                        }
                        if page.allows("newTab") && model.target != nil {
                            icon("New tab", "plus", op: "newTab") { panel(.newTab) }
                        }
                    }
                    .font(.callout)
                    .padding(.horizontal, 8)
                }
                .onChange(of: page.tabs.first(where: \.active)?.id, initial: true) {
                    if let active = page.tabs.first(where: \.active) { reader.scrollTo(active.id) }
                }
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        HStack(spacing: 4) {
            icon("Back", "chevron.backward", op: "back") { model.perform(.input(.back)) }
            icon("Forward", "chevron.forward", op: "forward") { model.perform(.input(.forward)) }
            if page.allows("navigate"), model.target != nil {
                Button { panel(.navigate) } label: {
                    HStack {
                        location
                        Image(systemName: "pencil").font(.caption)
                    }
                    .padding(.horizontal, 8)
                    .frame(minHeight: 34)
                    .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
                    .browserControlTarget()
                }
                .disabled(!model.permits("navigate"))
                .accessibilityLabel("Open address")
                .accessibilityValue(page.address.isEmpty ? page.label : page.address)
                .accessibilityIdentifier("sharedBrowser.navigate")
            } else {
                location
            }
            icon("Reload page", "arrow.clockwise", op: "reload") { model.perform(.input(.reload)) }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        Divider()
    }

    private var location: some View {
        Text(verbatim: page.address.isEmpty ? page.label : page.address)
            .lineLimit(1).truncationMode(.middle)
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func icon(
        _ title: String, _ symbol: String, op: String, id: String? = nil, action: @escaping () -> Void
    ) -> some View {
        if page.allows(op) {
            Button(action: action) {
                Image(systemName: symbol)
                    .frame(minWidth: 34, minHeight: 38)
                    .browserControlTarget()
            }
            .disabled(!model.permits(op))
            .accessibilityLabel(title)
            .accessibilityIdentifier("sharedBrowser.\(id ?? op)")
            .help(title)
        }
    }
}

struct BrowserPanel: View {
    let sheet: BrowserSheet
    let model: SharedBrowserModel
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""

    private var desktop: Bool { model.session?.kind == "computer" }

    private var canOpen: Bool {
        model.target?.accepts(address) == true && model.permits(sheet == .newTab ? "newTab" : "navigate")
    }

    private func openAddress() {
        guard canOpen else { return }
        model.perform(sheet == .newTab ? .newTab(address) : .navigate(address))
        dismiss()
    }

    var body: some View {
        NavigationStack {
            Group {
                if sheet == .activity {
                    history
                } else if let target = model.target {
                    ScrollView {
                        BrowserAddress(target: target, address: $address).padding()
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onSubmit { openAddress() }
                    .onAppear { address = sheet == .newTab ? target.initialAddress ?? "" : model.session?.address ?? "" }
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Open", action: openAddress)
                                .disabled(!canOpen)
                                .accessibilityIdentifier("sharedBrowser.go")
                        }
                    }
                }
            }
            .navigationTitle(desktop && sheet == .activity ? "Desktop activity" : sheet.rawValue)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(sheet == .activity ? "Done" : "Cancel") { dismiss() }
                        .accessibilityIdentifier("sharedBrowser.done")
                }
            }
        }
        .privacySensitive()
        #if os(macOS)
        .frame(minWidth: 400, idealWidth: 520, minHeight: 300, idealHeight: 440)
        #endif
    }

    @ViewBuilder private var history: some View {
        if let events = model.session?.events, !events.isEmpty {
            List(events.reversed()) { event in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(verbatim: event.actor == "human" ? "You" : event.actor.capitalized)
                        Spacer()
                        if let stamp = (try? Date(event.at, strategy: .iso8601.time(includingFractionalSeconds: true)))
                            ?? (try? Date(event.at, strategy: .iso8601)) {
                            Text(stamp.formatted(date: .abbreviated, time: .standard))
                        } else {
                            Text(verbatim: event.at)
                        }
                    }.font(.caption).foregroundStyle(.secondary)
                    Text(verbatim: event.title)
                }
                .padding(.vertical, 4)
            }
        } else {
            ContentUnavailableView(desktop ? "No desktop activity yet" : "No browser activity yet", systemImage: "clock")
        }
    }
}
