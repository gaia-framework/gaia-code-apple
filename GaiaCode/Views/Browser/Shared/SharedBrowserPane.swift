import GaiaSDK
import SwiftUI

struct SharedBrowserPane: View {
    let workspace: CodeWorkspaceClient
    let session: CodeSession
    let catalog: CodeCapabilities
    let uncovered: Bool
    let onActivity: (CodeBrowserActivity?) -> Void

    @Environment(\.scenePhase) private var phase
    @Environment(\.verticalSizeClass) private var vertical
    @FocusState private var typing: Bool
    @State private var model = SharedBrowserModel()
    @State private var dialog: BrowserSheet?
    @State private var confirm: Confirmation?
    @State private var viewing = true
    @State private var hiddenDesktop = false

    private enum Confirmation: Identifiable {
        case give(BrowserPageIdentity)
        case stop(String)

        var id: String {
            switch self {
            case .give: "give"
            case .stop: "stop"
            }
        }
    }

    private var visible: Bool { uncovered && phase == .active && viewing }

    private var browserContent: some View {
        VStack(spacing: 0) {
            if !viewing {
                ContentUnavailableView {
                    Label("View hidden", systemImage: "eye.slash")
                } description: {
                    Text(hiddenDesktop ? "Hiding the desktop doesn’t return control. Show it again to check who has control." : "The browser stays open. Hiding the view doesn’t change who has control.")
                } actions: {
                    Button(hiddenDesktop ? "Show desktop" : "Show browser") { viewing = true }
                        .accessibilityIdentifier("sharedBrowser.show")
                }
            } else if visible {
                if let issue = model.issue {
                    HStack {
                        Label(issue, systemImage: "exclamationmark.triangle").font(.callout)
                        Spacer()
                        Button("Refresh") { model.reload() }
                            .disabled(model.busy)
                    }
                    .padding(10)
                } else if let notice = model.notice {
                    Text(notice).font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                if let page = model.session {
                    browser(page)
                } else if model.busy {
                    ProgressView("Connecting…").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if !model.stale {
                    BrowserDestinations(model: model)
                } else {
                    Spacer()
                }
            } else {
                ContentUnavailableView(model.target?.kind == "computer" ? "Desktop paused" : "Browser paused", systemImage: "pause.circle")
            }
        }
        .privacySensitive()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            model.viewport = CodeBrowserViewport(width: Int(size.width), height: Int(max(160, size.height - 140)))
        }
    }

    private var monitoredBrowser: some View {
        browserContent
            .onChange(of: visible, initial: true) {
                if visible, let api = try? workspace.sharedBrowser(session: session, catalog: catalog) {
                    model.show(api, workspaceReady: session.browserWorkspaceReady)
                } else {
                    dialog = nil
                    confirm = nil
                    model.hide()
                }
            }
            .onChange(of: session.browserWorkspaceReady) { model.workspaceReady = session.browserWorkspaceReady }
            .onDisappear { model.hide() }
            .onChange(of: model.session.map(CodeBrowserActivity.init)) {
                if visible { onActivity(model.session.map(CodeBrowserActivity.init)) }
            }
            .onChange(of: model.stale) {
                if visible && !model.stale { onActivity(model.session.map(CodeBrowserActivity.init)) }
            }
    }

    var body: some View {
        monitoredBrowser
            .sheet(item: $dialog) { item in
                BrowserPanel(sheet: item, model: model)
            }
            .alert(item: $confirm) { which in
                switch which {
                case .give(let page):
                    return Alert(
                        title: Text("Give the agent control?"),
                        message: Text(page.sharingNotice + "Page content and screenshots can go to the model and be saved with this run. "
                                      + "The agent can use the browser on your next prompt. Take over to pause its input."),
                        primaryButton: .default(Text("Give control")) {
                            model.giveControl(on: page)
                        },
                        secondaryButton: .cancel())
                case .stop(let sessionID):
                    if model.session?.kind == "computer" {
                        return Alert(
                            title: Text("Return desktop control?"),
                            message: Text("Your view closes and the original run can use the desktop again."),
                            primaryButton: .default(Text("Return control")) {
                                if sessionID == model.session?.id { model.stop() }
                            },
                            secondaryButton: .cancel())
                    }
                    return Alert(
                        title: Text("Stop this browser?"),
                        message: Text("This ends the shared session for everyone on this task."),
                        primaryButton: .destructive(Text("Stop")) {
                            if sessionID == model.session?.id { model.stop() }
                        },
                        secondaryButton: .cancel())
                }
            }
            .onChange(of: model.session?.id) {
                dialog = nil
                confirm = nil
            }
            .onChange(of: model.currentPage) {
                if dialog != .activity { dialog = nil }
                if case .give = confirm { confirm = nil }
            }
    }

    @ViewBuilder private func browser(_ page: CodeBrowserSession) -> some View {
        if !typing || vertical != .compact {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    owner(page)
                    Spacer(minLength: 0)
                    controls(page)
                        .fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 4) {
                    owner(page)
                    controls(page)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            Divider()
            BrowserNavigation(page: page, model: model, panel: { dialog = $0 })
        }
        BrowserSurface(page: page, model: model)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        if page.human, page.allows("key") || page.allows("text") || page.allows("scroll") {
            Divider()
            BrowserInputBar(page: page, model: model, typing: $typing)
        }
    }

    private func owner(_ page: CodeBrowserSession) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: page.label)
                .lineLimit(1)
                .font(.callout.weight(.semibold))
                .help(page.label)
            let controlStatus: LocalizedStringKey = page.human ? "You have control" : "Agent has control"
            Text(model.stale ? "View paused" : controlStatus)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("sharedBrowser.owner")
        }
    }

    private func controls(_ page: CodeBrowserSession) -> some View {
        let desktop = page.kind == "computer"
        let stopLabel = desktop ? "Return control" : "Stop browser"

        return HStack(spacing: 8) {
            if page.human && page.allows("release") {
                Button { confirm = .give(BrowserPageIdentity(page)) } label: {
                    Text("Give control").browserControlTarget()
                }
                    .disabled(!model.permits("release"))
                    .accessibilityIdentifier("sharedBrowser.release")
            } else if page.allows("takeover") {
                Button("Take over") { model.perform(.takeover) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.permits("takeover"))
                    .accessibilityIdentifier("sharedBrowser.takeover")
            }
            Menu {
                Button("Activity", systemImage: "clock") { dialog = .activity }
                Button("Hide view", systemImage: "eye.slash") {
                    hiddenDesktop = desktop
                    viewing = false
                }
                Button("Refresh view", systemImage: "arrow.clockwise") { model.reload() }
                    .disabled(model.busy)
                if model.image != nil {
                    Button("Zoom in", systemImage: "plus.magnifyingglass") { model.zoomIn() }
                        .disabled(model.zoom >= 4)
                    if model.zoom > 1 {
                        Button("Reset zoom", systemImage: "minus.magnifyingglass") { model.resetZoom() }
                    }
                }
                if page.allows("resize") {
                    Button("Fit to pane", systemImage: "arrow.up.left.and.arrow.down.right") {
                        model.perform(.input(.resize(model.viewport)))
                    }.disabled(!model.permits("resize"))
                }
            } label: {
                Label(desktop ? "Desktop options" : "Browser options", systemImage: "ellipsis.circle")
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 32, minHeight: 32)
                    .browserControlTarget()
            }
            .menuIndicator(.hidden)
            .accessibilityIdentifier("sharedBrowser.options")
            if page.actions.contains("close") {
                Button(role: desktop ? nil : .destructive) { confirm = .stop(page.id) } label: {
                    Label(stopLabel, systemImage: desktop ? "arrow.uturn.backward.circle" : "stop.circle")
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 32, minHeight: 32)
                        .browserControlTarget()
                }
                .help(stopLabel)
                .disabled(!model.permits("close"))
                .accessibilityIdentifier("sharedBrowser.stop")
            }
        }
    }
}

struct BrowserActivityRow: View {
    let activity: CodeBrowserActivity
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack {
                Image(systemName: "globe")
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: activity.title.isEmpty ? activity.target : activity.title)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    Text("\(activity.target) · \(activity.controller == "human" ? "You have control" : "Agent has control")")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.forward").font(.caption)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Open shared view")
        .accessibilityIdentifier("sharedBrowser.activity")
        .privacySensitive()
    }
}
