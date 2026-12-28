import GaiaSDK

extension CodeSession {
    var browserWorkspaceReady: Bool { state == "review" && review != nil }
}

/// Keep confirmation scoped to the displayed page without retaining its image.
struct BrowserPageIdentity: Equatable {
    private let sessionID: String
    private let targetID: String
    private let version: Int
    private let controller: String
    private let address: String
    private let tab: CodeBrowserSession.Tab?
    private let event: String?
    private let sharingAllowed: Bool
    private let chromeTabs: [CodeBrowserSession.Tab]
    private let chrome: Bool

    var sharingNotice: String {
        guard chrome else { return "" }
        let subject = chromeTabs.count > 1 ? "All \(chromeTabs.count) selected Chrome tabs stay" : "This Chrome tab stays"
        return "\(subject) shared in the background, even when minimized, until you stop sharing. "
    }

    init(_ page: CodeBrowserSession) {
        sessionID = page.id
        targetID = page.targetId
        version = page.version
        controller = page.controller
        address = page.address
        tab = page.tabs.first(where: \.active)
        event = page.events.last?.id
        sharingAllowed = page.allows("release")
        chrome = page.kind == "chrome"
        chromeTabs = chrome ? page.tabs : []
    }
}
