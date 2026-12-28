import Observation

// Resizing an iPad can replace the navigation stack with a split view.
// Keep the panes with the selection, outside either navigation hierarchy.
@MainActor @Observable
final class SessionPanes {
    enum Pane { case changes, history, side }
    private(set) var tab = Pane.history
    private var conversation = Pane.history
    var inspecting = false
    let historyWindow = ConversationWindow()
    let discussion: SideDiscussionViewModel
    let coding: CodingTurnModel
    var files = SessionFiles()

    init(discussion: SideDiscussionViewModel? = nil, coding: CodingTurnModel? = nil) {
        self.discussion = discussion ?? SideDiscussionViewModel()
        self.coding = coding ?? CodingTurnModel()
    }

    func showInspector(canDiscuss: Bool) {
        if tab == .changes { select(canDiscuss ? conversation : .history) }
        inspecting = true
    }

    func select(_ pane: Pane) {
        tab = pane
        if pane == .changes { inspecting = false }
        else { conversation = pane }
    }
}
