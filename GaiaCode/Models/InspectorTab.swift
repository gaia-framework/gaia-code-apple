import Foundation
import GaiaSDK

enum InspectorTab: String, Identifiable, CaseIterable {
    case changes = "Changes"
    case files = "Files"
    case checks = "Checks"
    case terminal = "Terminal"
    case sharedBrowser = "Browser"
    case side = "Side chat"

    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .changes: "doc.on.doc"
        case .files: "folder"
        case .checks: "checkmark.circle"
        case .terminal: "terminal"
        case .sharedBrowser: "globe"
        case .side: "text.bubble"
        }
    }

    static func available(_ catalog: CodeCapabilities, in session: CodeSession) -> [Self] {
        var tabs = [Self.changes]
        let editing = catalog.allowsEditing(session)
        if editing { tabs.append(.files) }
        if catalog.canReview { tabs.append(.checks) }
        if editing && (catalog.allowsShell(session) || catalog.allowsCommand(session)) {
            tabs.append(.terminal)
        }
        if catalog.allowsBrowser(session) { tabs.append(.sharedBrowser) }
        if catalog.sideChat == true { tabs.append(.side) }
        return tabs
    }
}

enum InspectorSelection: Hashable {
    case tool(InspectorTab)
    case file(FilePath)
    case browser
}
