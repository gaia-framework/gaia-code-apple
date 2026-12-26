import SwiftUI

#if os(macOS)
    import AppKit
    import GaiaSDK
#endif

@main
struct GaiaCodeApp: App {
    var body: some Scene {
        WindowGroup("GAIA Code") {
            #if DEBUG
                if CommandLine.arguments.contains("--ui-test-documents") {
                    DocumentsPreview()
                } else {
                    root
                }
            #else
                root
            #endif
        }
        #if os(macOS)
            .commands {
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
    }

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
