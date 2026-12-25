import GaiaCodeReview
import GaiaSDK
import SwiftUI

struct SessionDetail: View {
    let workspace: CodeWorkspaceClient
    let id: String
    let catalog: CodeCapabilities
    @Binding var visibility: NavigationSplitViewVisibility
    @Binding var toolPresented: Bool
    let refreshID: UUID
    let refresh: () async -> Void
    let changed: (CodeSession) -> Void
    @State private var tool: Tool?
    @State private var tab = Pane.changes
    @State private var session: CodeSession?
    @StateObject private var discussion = SideDiscussionViewModel()
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum Pane { case changes, history, side }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Picker("Session pane", selection: $tab) {
                    Label("Changes", systemImage: "doc.on.doc").tag(Pane.changes)
                    Label("Activity", systemImage: "clock").tag(Pane.history)
                    if catalog.sideChat == true {
                        Label("Discuss", systemImage: "text.bubble").tag(Pane.side)
                    }
                }
                .modifier(SessionPickerStyle(compact: typeSize.isAccessibilitySize || (width == .compact && typeSize >= .xxLarge)))
                .labelsHidden()
                .disabled(session == nil)
                if width != .compact {
                    Button(
                        visibility == .detailOnly ? "Show sidebar" : "Expand pane",
                        systemImage: visibility == .detailOnly
                            ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
                    ) {
                        withAnimation(reduceMotion ? nil : .default) { visibility = visibility == .detailOnly ? .all : .detailOnly }
                    }.labelStyle(.iconOnly)
                    .keyboardShortcut("0")
                    .help(visibility == .detailOnly ? "Show sidebar" : "Expand pane")
                }
            }
            .padding(.horizontal).padding(.vertical, 9)
            #if os(macOS)
                .frame(maxWidth: .infinity)
            #endif
            Divider()
            ZStack {
                CodeReviewView(
                    api: workspace.sessions, id: id, catalog: catalog, workspace: workspace, refreshID: refreshID,
                    sessionChanged: { item in
                        session = item
                        if let item { changed(item) }
                    }
                )
                .opacity(tab == .changes || session == nil ? 1 : 0)
                .allowsHitTesting(tab == .changes || session == nil).accessibilityHidden(
                    tab != .changes && session != nil)
                if tab == .history, let session { SessionHistory(item: session) }
                if tab == .side, catalog.sideChat == true, session != nil {
                    SideDiscussion(api: workspace.sessions, id: id, model: discussion)
                }
            }
        }
        #if os(macOS)
            .background(Color(nsColor: .windowBackgroundColor))
        #endif
        .toolbar {
            if let session, catalog.allowsEditing(session) {
                Button("Files", systemImage: "folder") { tool = .files }
                    .keyboardShortcut("o")
                let merge = catalog.mergePreview == true && catalog.allowsManagedReview(session)
                let guest = !catalog.extensions(for: session).isEmpty
                let rebase = catalog.allowsRebase(session)
                if merge || guest || rebase {
                    Menu("Workspace tools", systemImage: "wrench.and.screwdriver") {
                        if rebase {
                            Button("Rebase branch", systemImage: "arrow.triangle.branch") { tool = .rebase }
                        }
                        if merge {
                            Button("Merge file", systemImage: "arrow.triangle.merge") { tool = .merge }
                        }
                        if guest {
                            Button("Extensions", systemImage: "puzzlepiece.extension") { tool = .extensions }
                        }
                    }
                }
                if catalog.allowsShell(session) || catalog.allowsCommand(session) {
                    let shell = catalog.allowsShell(session)
                    let debugOnly = shell && !catalog.allowsCommand(session)
                    let title = debugOnly ? "Debugger" : (shell ? "Terminal" : "Run command")
                    Button(title, systemImage: debugOnly ? "ladybug" : "terminal") {
                        tool = shell ? .shell : .command
                    }.keyboardShortcut("`")
                }
            }
        }
        .onChange(of: catalog.sideChat) {
            if tab == .side && catalog.sideChat != true { tab = .changes }
        }
        .onChange(of: tool?.id) { toolPresented = tool != nil }
        .workspacePresentation(
            item: $tool,
            onDismiss: {
                toolPresented = false
                Task { await refresh() }
            }
        ) { choice in
            if choice == .shell {
                TerminalSheet(workspace: workspace, id: id, catalog: catalog)
            } else {
                RemoteTool(workspace: workspace, id: id, catalog: catalog, tool: choice)
            }
        }
    }
}


private struct SessionPickerStyle: ViewModifier {
    let compact: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if compact { content.pickerStyle(.menu) } else { content.pickerStyle(.segmented) }
    }
}

private extension View {
    @ViewBuilder func workspacePresentation<Presented: View>(
        item: Binding<Tool?>, onDismiss: @escaping () -> Void,
        @ViewBuilder content: @escaping (Tool) -> Presented
    ) -> some View {
        #if os(iOS)
        fullScreenCover(item: item, onDismiss: onDismiss, content: content)
        #else
        sheet(item: item, onDismiss: onDismiss, content: content)
        #endif
    }
}
