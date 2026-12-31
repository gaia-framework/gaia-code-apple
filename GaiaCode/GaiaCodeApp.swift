import SwiftUI

#if os(macOS)
    import AppKit
    import GaiaSDK
#endif

@main
struct GaiaCodeApp: App {
    var body: some Scene {
        WindowGroup("GAIA Code") {
            windowContent.modifier(SessionHandoff())
        }
        #if os(macOS)
            .defaultSize(width: 1240, height: 780)
            .commands { applicationCommands }
        #endif
    }

    @ViewBuilder private var windowContent: some View {
        #if DEBUG
            if CommandLine.arguments.contains("--ui-test-documents") {
                if let preview = try? DocumentsPreview() {
                    preview
                } else {
                    ContentUnavailableView("Couldn’t load the document fixture", systemImage: "doc.badge.ellipsis")
                }
            } else {
                root
            }
        #else
            root
        #endif
    }

    #if os(macOS)
    @CommandsBuilder private var applicationCommands: some Commands {
        SessionSidebarCommands()
        CommandGroup(after: .appInfo) {
            Button("Check Local Agent Status…") {
                Task { @MainActor in
                    let status = await LocalAgentStatusClient.check()
                    let alert = NSAlert()
                    alert.messageText = "Local Agent"
                    alert.informativeText = status
                    alert.runModal()
                }
            }
            Button("Check for Local Agent Updates…") {
                Task { @MainActor in
                    let result = await LocalAgentStatusClient.requestUpdateCheck()
                    let alert = NSAlert()
                    alert.messageText = "Local Agent updates"
                    alert.informativeText = result
                    alert.runModal()
                }
            }
        }
    }
    #endif

    @ViewBuilder private var root: some View {
        #if os(macOS)
            CodeHome()
                .frame(minWidth: 760, minHeight: 480)
        #elseif DEBUG
            if CommandLine.arguments.contains("--ui-test-conversation") {
                ConversationPreview()
            } else if CommandLine.arguments.contains("--ui-test-workspace") {
                WorkspacePreview()
            } else if CommandLine.arguments.contains("--ui-test-editor") {
                EditorPreview()
            } else if CommandLine.arguments.contains("--ui-test-linked") {
                LinkedTasksPreview()
            } else {
                CodeHome()
            }
        #else
            CodeHome()
        #endif
    }
}

#if os(macOS)
extension FocusedValues {
    @Entry var sessionsSidebar: Binding<NavigationSplitViewVisibility>?
}

// The system toolbar item moves between columns. Register the shortcut once
// for the window so it still works after that toolbar item disappears.
private struct SessionSidebarCommands: Commands {
    @FocusedValue(\.sessionsSidebar) private var visibility

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            if let visibility {
                Button(visibility.wrappedValue == .detailOnly ? "Show Sessions Sidebar" : "Hide Sessions Sidebar") {
                    visibility.wrappedValue = visibility.wrappedValue == .detailOnly ? .all : .detailOnly
                }
                .keyboardShortcut("0")
            }
        }
    }
}
#endif
