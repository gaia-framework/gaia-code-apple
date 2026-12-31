#if DEBUG
    import SwiftUI
    import GaiaCodeReview
    @testable import GaiaSDK

    struct DocumentsPreview: View {
        @State private var panes = SessionPanes()
        @State private var toolPresented = false
        @State private var preferredWidth = 0.0
        @State private var refreshID = UUID()
        @State private var items: [CodeSession] = []
        @State private var workspace: CodeWorkspaceClient
        @State private var openedLink: URL?
        private let catalog: CodeCapabilities

        init() throws {
            _workspace = State(initialValue: try Self.fixtureWorkspace())
            let data = try DocumentsProtocol.capabilities(browser: FixtureBrowser.enabled)
            catalog = try JSONDecoder().decode(CodeCapabilities.self, from: data)
        }

        static func fixtureWorkspace(browser: Bool = FixtureBrowser.enabled,
                                     voice: Bool = false) throws -> CodeWorkspaceClient {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [DocumentsProtocol.self]
            let host: String
            if voice {
                host = "voice.documents.invalid"
            } else {
                host = browser ? "browser.documents.invalid" : "documents.invalid"
            }
            guard let endpoint = URL(string: "https://\(host)/api/v1") else { throw URLError(.badURL) }
            return try CodeWorkspaceClient(
                endpoint: endpoint,
                codeToken: "fixture-\(UUID().uuidString)", expiresAt: nil,
                session: URLSession(configuration: configuration))
        }

        var body: some View {
            if CommandLine.arguments.contains("--fixture-voice") {
                content.modifier(CodeSpeechScope(workspace: workspace, catalog: catalog))
            } else if CommandLine.arguments.contains("--fixture-capture-link") {
                content.environment(\.openURL, OpenURLAction { url in
                    if url.scheme == "gaia-code", CommandLine.arguments.contains("--fixture-decline-link") {
                        return .discarded
                    }
                    openedLink = url
                    return .handled
                })
                .alert("Link destination", isPresented: Binding(
                    get: { openedLink != nil }, set: { if !$0 { openedLink = nil } }
                )) {
                    Button("OK") { openedLink = nil }
                } message: {
                    Text(verbatim: openedLink?.absoluteString ?? "")
                }
            } else {
                content
            }
        }

        private func sessionBrowser(createOnLoad: Bool = false) -> some View {
            SessionBrowser(workspace: workspace, renew: {
                // Fixture credentials never expire.
            }, disconnected: { _ in
                // The preview has no pairing screen to return to.
            }, createOnLoad: createOnLoad)
        }

        @ViewBuilder private var content: some View {
            if CommandLine.arguments.contains("--fixture-create") {
                sessionBrowser(createOnLoad: true)
            } else if CommandLine.arguments.contains("--fixture-assistant-create") {
                CodePrompt(api: workspace.api.codeSessions, targets: catalog.targets, item: nil, model: catalog.model,
                           models: catalog.selectableModels, catalog: catalog) { _ in
                    // Keep the standalone Assistant form mounted for inspection.
                }
            } else if CommandLine.arguments.contains("--fixture-assistant-review") {
                NavigationStack {
                    CodeReviewView(api: CodeSessionsClient(api: workspace.api), id: "calendar", catalog: catalog)
                }
            } else if CommandLine.arguments.contains("--fixture-organizer") {
                List {
                    SessionOrganizer(
                        api: workspace.sessions, items: items, projects: true, archive: true,
                        refreshID: refreshID, catalog: catalog, renamed: { items = [$0] }
                    ) { _ in
                        // This standalone list has no parent project filter to refresh.
                    }
                }
                .codeSessionNameDialogs()
                .task {
                    if let item = try? await workspace.sessions.detail(id: "calendar") {
                        items = [item]
                    }
                }
            } else if CommandLine.arguments.contains("--fixture-routines") {
                let assistant = CommandLine.arguments.contains("--fixture-assistant")
                CodeRoutinesButton(
                    api: assistant ? CodeSessionsClient(api: workspace.api) : workspace.sessions,
                    catalog: catalog
                ) { _ in
                    // Keep the routines picker mounted instead of navigating to a new task.
                }
            } else if CommandLine.arguments.contains("--fixture-workspace") {
                sessionBrowser()
                    #if os(macOS)
                    // Exercise all three columns even when AppKit restores a
                    // narrow test window from a previous run.
                    .frame(minWidth: wideFixture ? 1220 : nil, minHeight: wideFixture ? 690 : nil)
                    .onAppear {
                        guard wideFixture else { return }
                        // An enlarged window can otherwise retain its old origin
                        // with the composer underneath the Dock.
                        DispatchQueue.main.async {
                            guard let window = NSApp.windows.first(where: \.canBecomeMain),
                                  let available = window.screen?.visibleFrame else { return }
                            window.setFrame(NSRect(origin: available.origin, size: NSSize(
                                width: min(available.width, 1280), height: min(available.height, 780)
                            )), display: true)
                            window.center()
                        }
                    }
                    #endif
            } else {
                session
            }
        }

        #if os(macOS)
        private var wideFixture: Bool {
            guard CommandLine.arguments.contains("--fixture-wide"), let screen = NSScreen.main else { return false }
            return screen.visibleFrame.width >= 1220 && screen.visibleFrame.height >= 750
        }
        #endif

        private var session: some View {
            NavigationStack {
                SessionDetail(
                    workspace: workspace, id: "calendar", catalog: catalog, panes: panes,
                    toolPresented: $toolPresented,
                    preferredWidth: $preferredWidth, refreshID: refreshID,
                    refresh: { refreshID = UUID() }, changed: { _ in
                        // The detail fixture has no sidebar to update.
                    })
                    .onAppear {
                        #if targetEnvironment(simulator) && os(iOS)
                        FixtureMedia.seedClipboard()
                        #endif
                        if CommandLine.arguments.contains("--fixture-activity") {
                            panes.select(.history)
                        }
                    }
                    .navigationTitle("Session")
                    #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                    #endif
            }
        }
    }

    /// Intercepts only this fixture's ephemeral session. Never register globally.
    private final class DocumentsProtocol: URLProtocol, @unchecked Sendable {
        private static let scope = ProcessInfo.processInfo.environment["GAIA_EDITOR_TEST_SCOPE"]
            .flatMap(UUID.init(uuidString:)) ?? UUID()

        static let turnModels = CommandLine.arguments.contains("--fixture-turns")
            ? ["openai/gpt-6.3-astra", "openai/gpt-6.2-sol", "google/gemini-3.5-flash"] : []

        static func capabilities(browser: Bool, managed: [[String: Any]] = []) throws -> Data {
            var target: [String: Any] = [
                "id": "app", "name": "Calendar", "branch": "main", "host": "QA", "interactive": true
            ]
            var catalog: [String: Any] = [
                "enabled": true, "version": 1, "canCreate": true, "canReview": true, "sideChat": true,
                "routines": true, "workflows": true, "interactive": true, "questions": true, "groupedQuestions": true,
                "renameSessions": true, "draftScope": "fixture-documents-\(scope.uuidString)"
            ]
            if CommandLine.arguments.contains("--fixture-projects") { catalog["projects"] = true }
            if CommandLine.arguments.contains("--fixture-chat") {
                let webHost = "code.example"
                catalog["repositoryOptional"] = true
                catalog["webOrigin"] = "https://\(webHost)"
            }
            if CommandLine.arguments.contains("--fixture-publication") {
                catalog["customBranches"] = true
                catalog["actions"] = ["push", "draft", "ready", "merge"]
                if CommandLine.arguments.contains("--fixture-hosted-check-error") { catalog["ci"] = true }
                if CommandLine.arguments.contains("--fixture-assistant-create")
                    || CommandLine.arguments.contains("--fixture-assistant-review") {
                    catalog["interactive"] = false
                    target["interactive"] = false
                }
            }
            if browser { target["shell"] = true }
            if FixtureSharedBrowser.enabled { catalog["browserSessions"] = true }
            if let model = turnModels.first {
                target["agentDebug"] = true
                catalog["model"] = model
                catalog["models"] = turnModels
                catalog["turnModels"] = true
            }
            catalog["toolApprovals"] = true
            if FixtureAgents.enabled {
                catalog["delegationModes"] = ["standard", "team"]
                catalog["agentEdits"] = true
                catalog["sharedAgentEdits"] = true
            }
            if FixtureMedia.enabled {
                catalog["mediaInputs"] = ["Standard": ["image", "audio"], "Focused": ["video"]]
            }
            if CommandLine.arguments.contains("--fixture-steering") { catalog["steering"] = true }
            if CommandLine.arguments.contains("--fixture-effort") {
                target["agentDebug"] = true
                catalog["model"] = "Standard"
                catalog["models"] = ["Standard", "Focused", "Fast"]
                catalog["turnModels"] = true
                catalog["reasoningEfforts"] = ["Standard": ["none", "low", "high"], "Focused": ["medium", "xhigh"]]
            }
            if CommandLine.arguments.contains("--fixture-policy") {
                catalog["sessionPermissions"] = true
                target["autoApproveTools"] = ["code_workspace", "workspace_debug_start"]
            }
            if CommandLine.arguments.contains("--fixture-local-checkout") {
                target["host"] = "Local Agent · Studio Mac"
                target["local"] = true
            }
            catalog["targets"] = [target]
            if CommandLine.arguments.contains("--fixture-workspace-options") {
                target["host"] = "Managed Docker"
                target["baseBranches"] = ["main", "develop"]
                target["accessModes"] = CommandLine.arguments.contains("--fixture-full-option")
                    ? ["read", "workspace", "full"] : ["read", "workspace"]
                target["relatedTargetIds"] = ["widget", "alerts"]
                target["githubRepository"] = "example/calendar"
                target["githubAccount"] = true
                target["githubAccess"] = "contribute"
                catalog["targets"] = [target,
                    ["id": "widget", "name": "Widget", "host": "Managed Docker", "branch": "main",
                     "accessModes": ["read", "workspace"]],
                    ["id": "alerts", "name": "Alerts", "host": "Managed Docker", "branch": "develop"]
                ]
            }
            if CommandLine.arguments.contains("--fixture-many-targets") {
                let others: [[String: Any]] = (1...12).map { index in
                    ["id": "local-\(index)", "name": "Calendar \(index)", "host": "Local Agent · Studio Mac",
                     "local": true, "branch": "main", "interactive": true, "accessModes": ["read", "workspace"]]
                }
                target["host"] = "Managed Docker"
                target["relatedTargetIds"] = others.compactMap { $0["id"] as? String }
                catalog["targets"] = [target] + others
            }
            if CommandLine.arguments.contains("--fixture-import") {
                catalog["managedRepositories"] = true
                catalog["targets"] = managed
            }
            return try JSONSerialization.data(withJSONObject: catalog)
        }

        private static let samples = SampleDocuments(browserEnabled: false)
        private static let interactive = SampleDocuments(browserEnabled: true)

        override class func canInit(with _: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        private var delayedReply: Task<Void, Never>?

        override func stopLoading() {
            delayedReply?.cancel()
        }

        override func startLoading() {
            do {
                guard let url = request.url, let host = url.host,
                    ["documents.invalid", "browser.documents.invalid", "voice.documents.invalid"].contains(host),
                    let response = HTTPURLResponse(
                        url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])
                else { throw URLError(.badURL) }
                if CommandLine.arguments.contains("--fixture-local-stale"), request.httpMethod == "POST",
                   url.lastPathComponent == "sessions",
                   let conflict = HTTPURLResponse(url: url, statusCode: 409, httpVersion: nil, headerFields: nil) {
                    deliver(Data("{}".utf8), response: conflict)
                    return
                }
                let samples = url.host == "browser.documents.invalid" ? Self.interactive : Self.samples
                let data = try samples.response(for: request, url: url)
                if url.lastPathComponent == "side", request.httpMethod == "POST",
                    CommandLine.arguments.contains("--fixture-slow-answer") {
                    delayedReply = Task { [weak self] in
                        do { try await Task.sleep(for: .seconds(5)) } catch { return }
                        self?.deliver(data, response: response)
                    }
                } else {
                    deliver(data, response: response)
                }
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }

        private func deliver(_ data: Data, response: URLResponse) {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    private final class SampleDocuments: @unchecked Sendable {
        private let lock = NSLock()
        private struct Turn: Equatable {
            let id: UUID
            let version: Int
            let prompt: String
            let model: String
            let allowDebug: Bool
        }

        private var attempt = UUID().uuidString
        private var stopID: UUID?
        private var finalizedCall: String?
        private var stopped: [Turn] = []
        private var active: Turn?
        private var queued: Turn?
        private var version = 1
        private let withQuestion = CommandLine.arguments.contains("--fixture-question")
        private let grouped = CommandLine.arguments.contains("--fixture-question-group")
        private var answered = false
        private var clarifications: [[String: String]] = []
        private var loseNextAnswerStatus = false
        private var queuedActivity: String?
        private var guidance: [[String: String]] = []
        private var policy: [String: Bool]?
        private let running = CommandLine.arguments.contains("--fixture-running")
        private let tools = CommandLine.arguments.contains("--fixture-tools")
        private let effortEnabled = CommandLine.arguments.contains("--fixture-effort")
        private var selectedModel = "Standard"
        private var reasoningEffort: String? = "low"
        private var waitingForApproval = CommandLine.arguments.contains("--fixture-approval")
        private let startedAt = Date().addingTimeInterval(-42)
        private var followUp: String?
        private var media = FixtureMedia()
        private var sharedBrowser = FixtureSharedBrowser()
        private var followUpStartedAt: Date?
        private var activityStoppedAt: Date?
        private var stoppedActivity: Bool { activityStoppedAt != nil }
        private var title = "Keep meeting dates in local time"
        private var projectNames = ["schedule": "Schedule"]
        private var pinnedProjects = Set<String>()
        private var assignment: String?
        private var pinned = false
        private var projectVersion = 0
        private var discussions: [UUID: [(id: UUID, question: String)]] = [:]
        private var browser = FixtureBrowser()
        private var revisions: [String: Int] = [:]
        private var files = [
            "README.md": """
                # Calendar notes

                **Meeting times stay the same.** The week view now groups events by their start date in your local time zone.

                ## What changed

                - Evening meetings stay on the right day.
                - All-day reminders keep their original date.
                - The week view updates when you travel.

                > A call at 8 PM in New York on Friday appears on Saturday in London.

                ## Verification

                | View | Checks | Result |
                | --- | --- | --- |
                | Day | 6 | Passed |
                | Week | 4 | Passed |
                | Month | 2 | Passed |

                ## Implementation

                ~~~swift
                let day = Calendar.current.startOfDay(for: date)
                ~~~

                See the [test results](report.csv) and [layout report](index.html).
                """,
            "report.csv": """
                Device,Result,View,Checks,Duration,Notes
                iPhone,Passed,Day,3,0.12 s,"Midnight, local time"
                iPad,Passed,Day,2,0.06 s,Split view
                Mac,Passed,Day,1,0.04 s,Small window
                iPhone,Passed,Week,2,0.07 s,Clock change
                iPad,Passed,Week,1,0.02 s,Landscape
                Mac,Passed,Week,1,0.03 s,Keyboard navigation
                iPhone,Passed,Month,1,0.03 s,Large text
                iPad,Passed,Month,1,0.03 s,"Portrait, large text"
                """,
            "index.html": """
                <!doctype html><html lang="en"><head><meta charset="utf-8">
                <meta name="viewport" content="width=device-width, initial-scale=1">
                <title>Layout report</title>
                <style>
                :root {color-scheme:light dark; --accent:#086951; --panel:#e3f6ee; --line:#d3e1dc}
                @media (prefers-color-scheme:dark) {
                  :root {--accent:#7de6c0; --panel:#11372f; --line:#33524a}
                }
                body {font: 16px/1.5 system-ui; margin: auto; max-width: 42rem; padding: clamp(18px,5vw,40px)}
                header {font-size:.75rem; text-transform:uppercase; letter-spacing:.12em; font-weight:700; color:var(--accent)}
                h1 {font-size:clamp(1.8rem,7vw,3rem); margin:.3em 0 .6em; letter-spacing:-.04em}
                section {padding:1.25rem; background:var(--panel); color:var(--accent); border-radius:16px}
                strong {display:block; font-size:1.45rem}
                h2 {font-size:1.1rem; margin:2em 0 .5em}
                p {display:flex; gap:1em; justify-content:space-between; border-bottom:1px solid var(--line); padding:.8rem 0; margin:0}
                b {color:var(--accent); white-space:nowrap}
                </style></head><body>
                <header>Calendar · Weekly build</header>
                <h1>Layout report</h1>
                <section><strong>12 checks passed</strong>All three views passed in 0.4 seconds.</section>
                <h2>Results by view</h2>
                <p>Day <b>6 / 6</b></p><p>Week <b>4 / 4</b></p><p>Month <b>2 / 2</b></p>
                </body></html>
                """,
            "Example.swift": """
                import Foundation

                func start(for date: Date) -> Date {
                    return Calendar.current.startOfDay(for: date)
                }
                """,
        ]

        private let changeSibling = CommandLine.arguments.contains("--fixture-changed-sibling")

        private let browserEnabled: Bool

        init(browserEnabled: Bool) {
            self.browserEnabled = browserEnabled
            if !DocumentsProtocol.turnModels.isEmpty { title = "Fix calendar dates" }
            if browserEnabled {
                files["README.md"] = files["README.md"]?.replacingOccurrences(
                    of: "# Calendar notes\n", with: "# Calendar notes\n\n[Open layout report](./index.html)\n")
                files["launch.html"] = #"<div id="root"></div><script type="module" src="./App.tsx"></script>"#
                files["App.tsx"] = "export default function App() { return <h1>Weekly planner</h1> }"
            }
            guard changeSibling || CommandLine.arguments.contains("--fixture-multifile") else { return }
            files["Alpha.txt"] = ""
            files["Beta.txt"] = ""
            for index in 1...12 {
                let name = String(format: "File%02d.txt", index)
                files[name] = name
            }
        }

        /// Generate only the requested range, just like a paged deployment.
        private func historyPage(at start: Int) -> [String: Any] {
            let turns = (start..<min(start + 40, 100_000)).map { index in
                ["prompt": "Review the calendar change for item \(index + 1).",
                 "summary": "Calendar item \(index + 1) passed.", "model": "Standard"]
            }
            return ["history": turns, "historyStart": start, "historyTotal": 100_000]
        }

        private func pullRequest(_ repository: String, number: Int) -> String {
            "https://github.com/example/\(repository)/pull/\(number)"
        }

        private var checkoutReads = 0

        private func workspaceResponse(for url: URL) throws -> Data? {
            let result: [String: Any]
            switch url.lastPathComponent {
            case "capabilities":
                return try DocumentsProtocol.capabilities(browser: browserEnabled, managed: repositories.targets)
            case "branches" where CommandLine.arguments.contains("--fixture-many-branches"):
                let branches = (1...250).map { "feature/agenda-\($0)" }
                result = ["defaultBranch": "main", "branches": ["main", "develop"] + branches, "truncated": false]
            case "branches" where CommandLine.arguments.contains("--fixture-live-branches"):
                result = ["defaultBranch": "main", "branches": ["main", "develop", "release/widget"], "truncated": false]
            case "status" where CommandLine.arguments.contains("--fixture-local-checkout"):
                checkoutReads += 1
                if checkoutReads == 1, CommandLine.arguments.contains("--fixture-local-offline") {
                    throw URLError(.notConnectedToInternet)
                }
                let warnings = CommandLine.arguments.contains("--fixture-local-warnings")
                result = ["base": String(repeating: checkoutReads == 1 ? "a" : "b", count: 40),
                          "changed": warnings ? 1 : 0, "paths": warnings ? ["Agenda.swift"] : [], "check": !warnings]
            case "status" where CommandLine.arguments.contains("--fixture-many-targets"):
                let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
                let base = query?.first { $0.name == "baseBranch" }?.value
                result = ["base": String(repeating: base == "develop" ? "d" : "a", count: 40),
                          "changed": 0, "paths": [], "check": true]
            case "ci" where CommandLine.arguments.contains("--fixture-hosted-check-error"):
                throw URLError(.notConnectedToInternet)
            default: return nil
            }
            return try JSONSerialization.data(withJSONObject: result)
        }

        private var chatHistory = [[String: String]]()
        private var repositories = RepositoryPreview()
        private var boundToCalendar = false

        private func chatResponse(_ request: URLRequest, path: String) throws -> Data {
            if request.httpMethod == "POST" {
                let body = try Self.payload(request)
                guard let prompt = body["prompt"] as? String, body["requestId"] is String else {
                    throw URLError(.badServerResponse)
                }
                if path == "sessions" {
                    guard body["chatOnly"] as? Bool == true,
                          Set(body.keys).isSubset(of: ["prompt", "requestId", "chatOnly", "model", "reasoningEffort"]) else {
                        throw URLError(.badServerResponse)
                    }
                } else {
                    guard body["version"] as? Int == version, body["chatOnly"] == nil else {
                        throw URLError(.badServerResponse)
                    }
                    if body["targetId"] as? String == "app" { boundToCalendar = true }
                    version += 1
                }
                let response = boundToCalendar ? "Grouped meetings by local day." : "I can plan this without opening files."
                chatHistory.append(["prompt": prompt, "summary": response])
            }
            var item = session
            item["history"] = chatHistory
            item["title"] = "Plan calendar work"
            if !boundToCalendar {
                item["targetId"] = "@chat"
                item["chatOnly"] = true
                item["repository"] = "Chat"
                item["host"] = "GAIA"
                item["branch"] = ""
                item["suggestedTargetId"] = "app"
                item["review"] = nil
            }
            if path == "sessions", request.httpMethod == "GET" {
                return try JSONSerialization.data(withJSONObject: ["sessions": chatHistory.isEmpty ? [] : [item]])
            }
            return try JSONSerialization.data(withJSONObject: item)
        }

        func response(for request: URLRequest, url: URL) throws -> Data {
            lock.lock()
            defer { lock.unlock() }
            let path = url.pathComponents.dropFirst()
            let code = ["api", "v1", "code"]
            let calendar = code + ["sessions", "calendar"]
            if path.starts(with: code + ["voice"]) || path.starts(with: code + ["speech"]) {
                guard url.host == "voice.documents.invalid" || CommandLine.arguments.contains("--fixture-voice")
                else { throw URLError(.unsupportedURL) }
                let body = request.httpMethod == "POST" ? try Self.payload(request) : [:]
                if url.lastPathComponent == "stop", CommandLine.arguments.contains("--fixture-final-call") {
                    finalizedCall = body["id"] as? String
                }
                return try VoicePreview.response(url: url, body: body, finalizedCall: finalizedCall)
            }
            if CommandLine.arguments.contains("--fixture-import"), path.elementsEqual(code + ["github", "repositories"]) {
                if request.httpMethod == "POST" { return try repositories.apply(Self.payload(request)) }
                return try repositories.page(url)
            }
            if let workspace = try workspaceResponse(for: url) { return workspace }
            if CommandLine.arguments.contains("--fixture-chat"),
               !CommandLine.arguments.contains("--fixture-assistant-review"),
               ["sessions", "calendar", "turns"].contains(url.lastPathComponent) {
                return try chatResponse(request, path: url.lastPathComponent)
            }
            let result: [String: Any]
            switch url.lastPathComponent {
            case _ where FixtureAgents.enabled && path.starts(with: calendar + ["agents"]) && request.httpMethod == "GET":
                result = try FixtureAgents.transcript(url, start: startedAt)
            case "attachments" where request.httpMethod == "POST":
                result = try media.receive(Self.payload(request))
            case _ where path.starts(with: calendar + ["attachments"]) && request.httpMethod == "GET":
                return try media.download(url)
            case "00000000-0000-4000-8000-000000000001" where tools:
                let original = Self.diff.replacingOccurrences(of: "Calendar.current.", with: "Calendar.autoupdatingCurrent.")
                result = ["patch": original, "truncated": false]
            case "00000000-0000-4000-8000-000000000002" where tools:
                result = ["output": "CalendarTests passed\nExecuted 12 tests with 0 failures.", "truncated": false]
            case "sessions" where request.httpMethod == "GET": result = ["sessions": [session]]
            case "calendar" where loseNextAnswerStatus && request.httpMethod == "GET":
                loseNextAnswerStatus = false
                throw URLError(.notConnectedToInternet)
            case "calendar": result = session
            case _ where CommandLine.arguments.contains("--fixture-related")
                && ["widget", "alerts"].contains(path.last ?? ""):
                let widget = path.last == "widget"
                var child = session
                child["relatedTasks"] = nil
                child["parentTaskId"] = "calendar"
                child["id"] = path.last
                child["targetId"] = path.last
                child["title"] = widget ? "Keep the agenda in sync" : "Reschedule reminders"
                child["repository"] = widget ? "Widget" : "Alerts"
                child["host"] = widget ? "Managed Docker" : "Studio Mac"
                child["branch"] = widget ? "feature/agenda" : "feature/reminders"
                child["destination"] = widget ? "example/widget · feature/agenda → main" : "example/alerts · feature/reminders → main"
                child["pullRequest"] = widget ? pullRequest("widget", number: 27) : pullRequest("alerts", number: 8)
                child["pullRequestReady"] = widget
                child["history"] = widget
                    ? [["prompt": "Fix the agenda", "summary": "The agenda now updates."]]
                    : [["prompt": "Fix reminders", "summary": "Reminders follow the local calendar."]]
                result = child
            case "history" where CommandLine.arguments.contains("--fixture-scale"):
                let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
                guard let edge = query?.first, let value = edge.value.flatMap(Int.init),
                      (0...100_000).contains(value),
                      edge.name == "before" || edge.name == "start" else { throw URLError(.badURL) }
                result = historyPage(at: edge.name == "before" ? max(0, value - 40) : value)
            case "permissions" where policy != nil && request.httpMethod == "POST":
                let body = try Self.payload(request)
                guard body.count == 2, body["version"] as? Int == version,
                      body["permissions"] as? [String: Bool] == ["debug": false, "autoApprove": false]
                else { throw URLError(.badServerResponse) }
                policy = nil
                version += 1
                result = session
            case "approval" where waitingForApproval && request.httpMethod == "POST":
                let body = try Self.payload(request)
                let expected = CommandLine.arguments.contains("--fixture-reject") ? "reject" : "approve"
                guard body["approvalId"] as? String == "actions-1", body["decision"] as? String == expected,
                      body.count == 2 else { throw URLError(.badServerResponse) }
                waitingForApproval = false
                version += 1
                if CommandLine.arguments.contains("--fixture-lost-approval") {
                    throw URLError(.networkConnectionLost)
                }
                result = session
            case "turns" where DocumentsProtocol.turnModels.isEmpty && !running && followUp == nil && request.httpMethod == "POST":
                let body = try Self.payload(request)
                guard body["version"] as? Int == version, let prompt = body["prompt"] as? String,
                      !prompt.isEmpty else { throw URLError(.badServerResponse) }
                if CommandLine.arguments.contains("--fixture-publication"),
                   !CommandLine.arguments.contains("--fixture-assistant-review") {
                    guard let head = body["githubHead"] as? String, head == session["pushed"] as? String,
                          body["action"] == nil else { throw URLError(.badServerResponse) }
                }
                if CommandLine.arguments.contains("--fixture-policy") {
                    guard body["allowDebug"] == nil,
                          body["permissions"] as? [String: Bool] == ["debug": true, "autoApprove": true]
                    else { throw URLError(.badServerResponse) }
                    policy = body["permissions"] as? [String: Bool]
                }
                try media.accept(body)
                followUp = prompt
                followUpStartedAt = Date()
                if effortEnabled {
                    selectedModel = body["model"] as? String ?? "Standard"
                    reasoningEffort = body["reasoningEffort"] as? String
                }
                version += 1
                result = session
            case "stop" where CommandLine.arguments.contains("--fixture-activity") && request.httpMethod == "POST":
                let body = try Self.payload(request)
                let expected = running ? "calendar-run" : "follow-up"
                guard running || followUp != nil, !stoppedActivity,
                      body["version"] as? Int == version, body["attempt"] as? String == expected,
                      let key = body["requestId"] as? String, UUID(uuidString: key) != nil else {
                    throw URLError(.badServerResponse)
                }

                // A stop returns a pending receipt. The subsequent session read
                // retains the attempt and reports the final state of that run.
                version += 1
                var pending = session
                pending["state"] = "stopping"
                pending["question"] = nil
                pending["approval"] = nil
                pending["queuedPrompt"] = nil
                pending["queuedModel"] = nil
                pending["queuedReasoningEffort"] = nil
                queuedActivity = nil
                activityStoppedAt = Date()
                version += 1
                if CommandLine.arguments.contains("--fixture-lost-stop") {
                    throw URLError(.networkConnectionLost)
                }
                result = pending
            case "steer" where running && request.httpMethod == "POST":
                let body = try Self.payload(request)
                guard CommandLine.arguments.contains("--fixture-steering"), !waitingForApproval, !stoppedActivity,
                      body.count == 3, body["attempt"] as? String == "calendar-run",
                      let id = body["requestId"] as? String, UUID(uuidString: id) != nil,
                      let prompt = body["prompt"] as? String, !prompt.isEmpty
                else { throw URLError(.badServerResponse) }
                if !guidance.contains(where: { $0["id"] == id }) {
                    guidance.append(["id": id, "prompt": prompt, "at": startedAt.ISO8601Format(),
                                     "status": queuedActivity == nil ? "pending" : "undelivered"])
                    version += 1
                }
                result = session
            case "queue" where running && request.httpMethod == "POST":
                let body = try Self.payload(request)
                guard body["allowDebug"] == nil, queuedActivity == nil, body["attempt"] as? String == "calendar-run",
                      let prompt = body["prompt"] as? String, !prompt.isEmpty
                else { throw URLError(.badServerResponse) }
                try media.accept(body)
                queuedActivity = prompt
                for index in guidance.indices { guidance[index]["status"] = "applied" }
                if effortEnabled {
                    selectedModel = body["model"] as? String ?? "Standard"
                    reasoningEffort = body["reasoningEffort"] as? String
                }
                version += 1
                result = session
            case "turns", "queue", "stop":
                guard !DocumentsProtocol.turnModels.isEmpty, request.httpMethod == "POST",
                    path.dropLast().elementsEqual(calendar)
                else { throw URLError(.unsupportedURL) }
                if url.lastPathComponent == "stop" {
                    result = try stop(request)
                } else {
                    try submit(request, queue: url.lastPathComponent == "queue")
                    result = session
                }
            case "projects":
                result = try projects(request)
            case "rename" where request.httpMethod == "POST":
                let update = try Self.payload(request)
                guard update["previousTitle"] as? String == title, let newTitle = update["title"] as? String
                else { throw URLError(.badServerResponse) }
                version += 1
                title = newTitle
                result = session
            case "answer" where withQuestion && !answered && request.httpMethod == "POST":
                let reply = try Self.payload(request)
                if grouped {
                    guard reply["questionId"] as? String == "week", reply.count == 2,
                          let entries = reply["answers"] as? [[String: Any]],
                          entries.map(\.count) == [2, 2, 2],
                          entries.compactMap({ $0["id"] as? String }) == ["zone", "title", "notify"],
                          entries[0]["answer"] as? String == "Local time",
                          entries[1]["answer"] as? String == "Team calendar",
                          entries[2]["skip"] as? Bool == true else { throw URLError(.badServerResponse) }
                } else {
                    let expectSkip = CommandLine.arguments.contains("--fixture-skip")
                    guard reply["questionId"] as? String == "zone", reply.count == 2,
                          expectSkip ? (reply["skip"] as? Bool == true) : (reply["answer"] as? String == "Local time")
                    else { throw URLError(.badServerResponse) }
                }
                if let pending = session["question"] as? [String: Any] {
                    let prompts = pending["items"] as? [[String: Any]] ?? [pending]
                    let replies = reply["answers"] as? [[String: Any]] ?? [reply]
                    clarifications = zip(prompts, replies).compactMap { prompt, reply in
                        guard let text = prompt["text"] as? String else { return nil }
                        var entry = ["question": text]
                        entry["answer"] = reply["answer"] as? String
                        return entry
                    }
                }
                version += 1
                answered = true
                loseNextAnswerStatus = CommandLine.arguments.contains("--fixture-lost-answer-status")
                if loseNextAnswerStatus || CommandLine.arguments.contains("--fixture-lost-answer") {
                    throw URLError(.networkConnectionLost)
                }
                result = session
            case "shell" where browserEnabled && request.httpMethod == "POST":
                result = try browser.respond(Self.payload(request), version: version)
            case "browser" where FixtureSharedBrowser.enabled && request.httpMethod == "POST":
                result = try sharedBrowser.reply(Self.payload(request))
            case "workflow" where request.httpMethod == "GET": result = ["workflow": NSNull()]
            case "routines" where request.httpMethod == "GET":
                result = ["routines": [
                    ["id": "check", "name": "Check calendar", "targetId": "app", "kind": "checks",
                     "prompt": "", "model": "", "revision": "checks-1"],
                    ["id": "review", "name": "Review results", "targetId": "app", "kind": "review",
                     "prompt": "Summarize the calendar tests.", "model": "QA", "revision": "review-1",
                     "requiresPassing": "check"]
                ]]
            case "tree" where url.pathComponents.contains("debugger"):
                result = ["files": ["index.html", "src/App.tsx", "tests/App.tsx", "src/Clock.tsx", "sample.csv"]]
            case "tree": result = ["files": files.keys.sorted()]
            case "side" where path.elementsEqual(calendar + ["side"]):
                let initial = [
                    ["question": "Why did Friday’s meeting move to Saturday?",
                     "answer": "The week view grouped meetings by UTC. Your Friday evening call started after midnight UTC."],
                    ["question": "Did the saved meeting time change?",
                     "answer": "No. We only changed how the view groups meetings.\n\n~~~swift\nlet day = Calendar.current.startOfDay(for: date)\n~~~"],
                    ["question": "What did the tests cover?",
                     "answer": "All 12 checks passed across the day, week and month views. See the [test results](report.csv) or [layout report](index.html)."],
                ]
                let replies = try discussion(request).map {
                    ["question": $0.question, "answer": "Calendar checks passed. No files changed."]
                }
                result = ["messages": initial + replies]
            case "file" where request.httpMethod == "POST":
                let saved = try save(request)
                result = session
                if changeSibling, saved == "Alpha.txt", revisions["Beta.txt"] == nil {
                    // A separate write follows the receipt for Alpha.
                    files["Beta.txt"] = "Remote update"
                    version += 1
                    revisions["Beta.txt"] = version
                }
            case "file":
                let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
                guard let path = items?.first(where: { $0.name == "path" })?.value, let content = files[path]
                else { throw URLError(.fileDoesNotExist) }
                result = ["path": path, "content": content, "revision": "file-\(revisions[path] ?? 1)"]
                if path == "README.md", version == 1, CommandLine.arguments.contains("--fixture-next-revision") {
                    // Simulate another client updating the checkout while the original tab is open.
                    files[path] = "# Updated calendar"
                    version += 1
                    revisions[path] = version
                }
            default: throw URLError(.unsupportedURL)
            }
            return try JSONSerialization.data(withJSONObject: result)
        }

        // Leave the attempt running so polling, returning to the session and queueing see the same snapshot.
        private func submit(_ request: URLRequest, queue: Bool) throws {
            let body = try Self.payload(request)
            let defaultModel = queue ? active?.model : (stopped.last?.model ?? DocumentsProtocol.turnModels.first)
            guard let requestID = body["requestId"] as? String, let id = UUID(uuidString: requestID),
                let expected = body["version"] as? Int, let raw = body["prompt"] as? String, raw.utf16.count <= 4000,
                let model = (body["model"] as? String) ?? defaultModel,
                DocumentsProtocol.turnModels.contains(model)
            else { throw URLError(.badServerResponse) }
            let prompt = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !prompt.isEmpty else { throw URLError(.badServerResponse) }
            let turn = Turn(id: id, version: expected, prompt: prompt, model: model, allowDebug: body["allowDebug"] as? Bool == true)
            if queue {
                guard let active, active.id != id, body["attempt"] as? String == attempt, body["allowDebug"] == nil
                else { throw URLError(.badServerResponse) }
                if queued == turn { return }
                guard queued == nil else { throw URLError(.badServerResponse) }
                queued = turn
            } else {
                if active == turn { return }
                guard active == nil, expected == version else { throw URLError(.badServerResponse) }
                attempt = UUID().uuidString
                stopID = nil
                active = turn
            }
            version += 1
        }

        private func stop(_ request: URLRequest) throws -> [String: Any] {
            let body = try Self.payload(request)
            guard let requestID = body["requestId"] as? String, let id = UUID(uuidString: requestID),
                body["attempt"] as? String == attempt, body["version"] is Int
            else { throw URLError(.badServerResponse) }
            if stopID == id { return session }
            guard let active, active.id != id, queued?.id != id else { throw URLError(.badServerResponse) }
            stopID = id
            version += 1
            let stopping = session
            // The host acknowledges the stop, then clears pending work before the next poll.
            stopped.append(active)
            self.active = nil
            queued = nil
            version += 1
            return stopping
        }

        private func projects(_ request: URLRequest) throws -> [String: Any] {
            if request.httpMethod == "POST" {
                let update = try Self.payload(request)
                guard update["version"] as? Int == projectVersion else { throw URLError(.badServerResponse) }
                let id = update["projectId"] as? String
                let calendar = update["sessionId"] as? String == "calendar"
                switch update["action"] as? String {
                case "create":
                    guard let name = update["name"] as? String else { throw URLError(.badServerResponse) }
                    projectNames["project-\(projectVersion)"] = name
                case "rename":
                    guard let id, projectNames[id] != nil, let name = update["name"] as? String
                    else { throw URLError(.badServerResponse) }
                    projectNames[id] = name
                case "assign" where calendar:
                    if let id, projectNames[id] == nil { throw URLError(.badServerResponse) }
                    assignment = id
                case "pinProject":
                    guard let id, projectNames[id] != nil, let value = update["pinned"] as? Bool
                    else { throw URLError(.badServerResponse) }
                    if value { pinnedProjects.insert(id) } else { pinnedProjects.remove(id) }
                case "pin" where calendar:
                    guard let value = update["pinned"] as? Bool else { throw URLError(.badServerResponse) }
                    pinned = value
                default:
                    throw URLError(.badServerResponse)
                }
                projectVersion += 1
            }
            var item: [String: Any] = ["sessionId": "calendar", "pinned": pinned]
            item["projectId"] = assignment
            let projects: [[String: Any]] = projectNames.sorted { $0.key < $1.key }.map { id, name in
                ["id": id, "name": name, "pinned": pinnedProjects.contains(id)]
            }
            return [
                "version": projectVersion, "items": pinned || assignment != nil ? [item] : [],
                "projects": projects
            ]
        }

        // Scope replies to this synthetic workspace, even when tests share a process.
        private func discussion(_ request: URLRequest) throws -> [(id: UUID, question: String)] {
            let prefix = "Bearer fixture-"
            guard let marker = request.value(forHTTPHeaderField: "Authorization"), marker.hasPrefix(prefix),
                let key = UUID(uuidString: String(marker.dropFirst(prefix.count)))
            else { throw URLError(.badServerResponse) }
            var replies = discussions[key] ?? []
            if request.httpMethod == "GET" { return replies }
            let body = try Self.payload(request)
            guard request.httpMethod == "POST", let value = body["requestId"] as? String,
                let id = UUID(uuidString: value), let question = body["question"] as? String,
                !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { throw URLError(.badServerResponse) }
            if let prior = replies.first(where: { $0.id == id }) {
                guard prior.question.utf8.elementsEqual(question.utf8) else { throw URLError(.badServerResponse) }
            } else {
                replies.append((id, question))
                discussions[key] = replies
            }
            return replies
        }

        private static func payload(_ request: URLRequest) throws -> [String: Any] {
            let object: Any
            if let body = request.httpBody {
                object = try JSONSerialization.jsonObject(with: body)
            } else if let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                object = try JSONSerialization.jsonObject(with: stream, options: [])
            } else {
                throw URLError(.badServerResponse)
            }
            guard let body = object as? [String: Any] else { throw URLError(.badServerResponse) }
            return body
        }

        private func save(_ request: URLRequest) throws -> String {
            let edit = try Self.payload(request)
            guard let path = edit["path"] as? String, files[path] != nil,
                let content = edit["content"] as? String, edit["version"] as? Int == version,
                edit["revision"] as? String == "file-\(revisions[path] ?? 1)"
            else { throw URLError(.badServerResponse) }
            files[path] = content
            version += 1
            revisions[path] = version
            return path
        }

        private var activity: [String: Any] {
            let start = running ? startedAt : Date(timeIntervalSince1970: 1_798_128_000)
            func event(_ kind: String, _ text: String, _ seconds: Double) -> [String: Any] {
                ["kind": kind, "text": text, "at": start.addingTimeInterval(seconds).ISO8601Format()]
            }
            var entries = [
                event("progress", "Checking how the week view groups events.", 1),
                event("reasoning", "The calendar groups events by UTC day. Evening meetings can land on the next date.", 12)
            ]
            for (index, reply) in clarifications.enumerated() {
                let label = reply["answer"] == nil ? "Question skipped" : "Question answered"
                var marker = event("clarification", label, 20)
                marker["id"] = "clarification:\(index)"
                entries.append(marker)
            }
            if !withQuestion || answered || stoppedActivity {
                entries.append(event("progress", "Testing meetings that cross midnight.", 26))
            }
            if tools {
                let currentState = stoppedActivity ? "stopped" : "running"
                entries.insert(contentsOf: [
                    ["kind": "tool", "text": "Read Example.swift", "operation": "read", "state": "completed",
                     "at": start.addingTimeInterval(4).ISO8601Format(), "path": "Example.swift"],
                    ["kind": "tool", "text": "Edited Example.swift", "operation": "edit", "state": "completed",
                     "at": start.addingTimeInterval(7).ISO8601Format(), "path": "Example.swift",
                     "id": "00000000-0000-4000-8000-000000000001", "hasDetail": true, "additions": 1, "deletions": 1],
                    ["kind": "tool", "text": "Calendar tests", "operation": "check",
                     "state": running ? currentState : "completed",
                     "command": "swift test --filter CalendarTests",
                     "at": start.addingTimeInterval(10).ISO8601Format(), "hasDetail": !running,
                     "id": "00000000-0000-4000-8000-000000000002"]
                ], at: 1)
            } else {
                entries.insert(event("tool", "Read Calendar/WeekView.swift", 4), at: 1)
            }
            if !running {
                entries.append(event("compaction", "Context automatically compacted", 38))
                entries.append(event("reasoning", "Using the viewer’s calendar preserves each event’s timestamp when the time zone changes.", 60))
                if !tools { entries.append(event("tool", "Ran 12 calendar tests", 71)) }
            }
            var result: [String: Any] = [
                "id": "calendar-run", "startedAt": start.ISO8601Format(),
                "status": running ? "running" : "completed", "entries": entries
            ]
            if FixtureAgents.enabled {
                result["agents"] = FixtureAgents.rows(running: running, start: start)
            }
            if tools {
                result["context"] = [
                    "inputTokens": 1480, "usableTokens": 4000, "reservedOutputTokens": 1000,
                    "windowTokens": 5000, "accuracy": running ? "estimated" : "measured",
                    "at": start.addingTimeInterval(running ? 20 : 66).ISO8601Format()
                ] as [String: Any]
            }
            if running, let activityStoppedAt {
                result["status"] = "stopped"
                result["finishedAt"] = activityStoppedAt.ISO8601Format()
            } else if !running {
                result["inputTokens"] = 1840
                result["outputTokens"] = 328
                result["finishedAt"] = start.addingTimeInterval(82).ISO8601Format()
            }
            return result
        }

        private static let diff = """
                diff --git a/Example.swift b/Example.swift
                --- a/Example.swift
                +++ b/Example.swift
                @@ -3,3 +3,3 @@
                 func start(for date: Date) -> Date {
                -    return date
                +    return Calendar.current.startOfDay(for: date)
                 }

                """
        private var session: [String: Any] {
            let initialModel = DocumentsProtocol.turnModels.first ?? "Standard"
            var history = [["prompt": "Fix the week view.", "summary": "Grouped meetings by local day.", "model": initialModel]]
            if CommandLine.arguments.contains("--fixture-history") {
                history = [
                    ["prompt": "Why do some meetings appear a day early?",
                     "summary": "The week view groups meetings by UTC. A Friday evening call can fall on Saturday in UTC.",
                     "model": "openai/gpt-6.2-sol"],
                    ["prompt": "Group meetings by local date. Keep the saved times unchanged.",
                     "summary": "I updated the week view to use the calendar’s local start of day.\n\n~~~swift\nreturn Calendar.current.startOfDay(for: date)\n~~~\n\nThe stored timestamps are unchanged.",
                     "model": initialModel],
                    ["prompt": "Did the daylight saving tests pass?",
                     "summary": "All 12 checks passed, including both clock changes.",
                     "model": initialModel],
                ]
            }
            var result: [String: Any] = [
                "id": "calendar", "title": title, "repository": "Calendar",
                "branch": "fix/local-time", "host": "QA", "model": initialModel, "state": "review",
                "updatedAt": "2026-01-01T00:00:00Z", "version": version, "targetId": "app",
                "review": [
                    "revision": "sample-\(version)", "diff": Self.diff, "truncated": false,
                    "files": [["path": "Example.swift", "status": "modified"]],
                    "checks": [["name": "Calendar tests", "status": "passed", "output": "12 tests passed."]],
                ] as [String: Any],
            ]
            if FixtureSharedBrowser.enabled { result["browserActivity"] = sharedBrowser.activity }
            if CommandLine.arguments.contains("--fixture-related") {
                let summary = """
                    Updated the week view in three repositories. No branches were merged.

                    | Repository | PR | Status |
                    | --- | --- | --- |
                    | Calendar | [#5](https://github.com/example/calendar/pull/5) | Ready |
                    | Widget | [#27](https://github.com/example/widget/pull/27) | Ready |
                    | Alerts | [#8](https://github.com/example/alerts/pull/8) | Draft |
                    """
                history = [["prompt": "Group dates by local day across the calendar apps. Don’t merge.", "summary": summary]]
                result["host"] = "Managed Docker"
                result["relatedTasks"] = [[
                    "id": "widget", "targetId": "widget", "repository": "Widget", "branch": "feature/agenda",
                    "host": "Managed Docker", "version": version, "state": "review", "needsInput": false,
                    "changedFiles": 1, "checks": ["passed"],
                    "pullRequest": pullRequest("widget", number: 27), "pullRequestReady": true
                ] as [String: Any], [
                    "id": "alerts", "targetId": "alerts", "repository": "Alerts", "branch": "feature/reminders",
                    "host": "Studio Mac", "version": version, "state": "review", "needsInput": false,
                    "changedFiles": 1, "checks": ["passed"],
                    "pullRequest": pullRequest("alerts", number: 8), "pullRequestReady": false
                ] as [String: Any]]
            }
            if CommandLine.arguments.contains("--fixture-publication") {
                let sha = String(repeating: "a1b2c3d4", count: 5)
                let draft = CommandLine.arguments.contains("--fixture-draft-pr")
                result["github"] = true
                result["baseBranch"] = "main"
                result["githubActions"] = ["push", "draft", "ready", "merge"]
                result["destination"] = "example/calendar · fix/local-time → main"
                result["commitRevision"] = "sample-\(version)"
                result["commitSha"] = sha
                result["pushed"] = sha
                result["pullRequest"] = pullRequest("calendar", number: 5)
                result["pullRequestReady"] = !draft
            }
            if CommandLine.arguments.contains("--fixture-browser-captures") {
                result["debugEvidence"] = [
                    ["label": "Workspace preview", "revision": "123456789abcdef", "jpeg": FixtureSharedBrowser.image],
                    // A JPEG marker alone is invalid, even when its base64 is well formed.
                    ["label": "after", "revision": "abc123", "jpeg": Data([0xFF, 0xD8, 0xFF]).base64EncodedString()]
                ]
            }
            for turn in stopped {
                history.append(["prompt": turn.prompt, "model": turn.model, "summary": "Task stopped."])
            }
            if let active {
                history.append(["prompt": active.prompt, "model": active.model])
                result["state"] = stopID == nil ? "running" : "stopping"
                result["message"] = stopID == nil ? "Preparing checkout" : "Stopping"
                result["model"] = active.model
                result["review"] = nil
                result["attempt"] = attempt
                result["queuedPrompt"] = queued?.prompt
                result["queuedModel"] = queued?.model
            } else if let last = stopped.last {
                result["state"] = "stopped"
                result["message"] = "Task stopped."
                result["model"] = last.model
                result["attempt"] = attempt
            }
            result["history"] = history
            if CommandLine.arguments.contains("--fixture-activity") {
                var turn: [String: Any] = [
                    "prompt": "Fix the week view so evening meetings stay on the right day. Run the calendar tests.",
                    "model": "Standard", "activity": activity, "clarifications": clarifications
                ]
                if effortEnabled {
                    result["reasoningEffort"] = "low"
                    turn["reasoningEffort"] = "low"
                }
                if CommandLine.arguments.contains("--fixture-steering") {
                    result["steerable"] = running && !stoppedActivity && !waitingForApproval
                    if !guidance.isEmpty {
                        result["steering"] = guidance
                        turn["steering"] = guidance
                    }
                }
                if running && stoppedActivity {
                    if CommandLine.arguments.contains("--fixture-lost-stop") {
                        // Older hosts can include the same notice in all three places.
                        turn["summary"] = "Task stopped."
                        result["message"] = "Stopped"
                    }
                    result["attempt"] = "calendar-run"
                    result["state"] = "stopped"
                    result["review"] = nil
                } else if running {
                    result["state"] = "running"
                    if waitingForApproval {
                        result["approval"] = [
                            "id": "actions-1", "summary": "Verify the calendar changes",
                            "createdAt": startedAt.ISO8601Format(),
                            "tools": [
                                ["name": "build", "summary": "Build the calendar module", "detail": "swift build"],
                                ["name": "check", "summary": "Run the date checks", "detail": "swift test --filter CalendarTests"]
                            ]
                        ] as [String: Any]
                    }
                    result["review"] = nil
                    result["attempt"] = "calendar-run"
                    result["queuedPrompt"] = queuedActivity
                    result["queuedAttachments"] = media.sent
                    if effortEnabled && queuedActivity != nil {
                        result["queuedModel"] = selectedModel
                        result["queuedReasoningEffort"] = reasoningEffort
                    }
                } else {
                    turn["summary"] = "Meetings now appear on the correct local date. I updated the week view and added a regression test for events near midnight.\n\n**All 12 calendar tests passed.**"
                }
                var history = [turn]
                if let followUp {
                    var next: [String: Any] = [
                        "id": "follow-up", "status": stoppedActivity ? "stopped" : "running",
                        "startedAt": (followUpStartedAt ?? startedAt).ISO8601Format(), "entries": []
                    ]
                    if let activityStoppedAt { next["finishedAt"] = activityStoppedAt.ISO8601Format() }
                    var response: [String: Any] = ["prompt": followUp, "model": selectedModel, "activity": next]
                    response["attachments"] = media.sent
                    if effortEnabled {
                        response["reasoningEffort"] = reasoningEffort
                        result["model"] = selectedModel
                        result["reasoningEffort"] = reasoningEffort
                    }
                    history.append(response)
                    result["state"] = stoppedActivity ? "stopped" : "running"
                    result["attempt"] = "follow-up"
                    result["permissions"] = policy
                    result["review"] = nil
                }
                result["history"] = history
            }
            if CommandLine.arguments.contains("--fixture-scale") {
                result.merge(historyPage(at: 99_960)) { _, value in value }
                result["message"] = nil
            }
            if withQuestion && !stoppedActivity {
                result["compaction"] = [
                    "state": answered ? "compacted" : "compacting", "at": "2026-01-01T00:00:00Z"
                ]
                if !answered, grouped {
                    let items: [[String: Any]] = [
                        ["id": "zone", "text": "Which time zone should the calendar use?",
                         "options": ["Universal time", "Local time"]],
                        ["id": "title", "text": "What should we call the calendar?",
                         "options": [], "draft": "Team"],
                        ["id": "notify", "text": "Who should receive calendar reminders?",
                         "options": ["Everyone", "Only the organizer"]]
                    ]
                    result["question"] = [
                        "id": "week", "text": "Calendar settings", "options": [], "items": items
                    ] as [String: Any]
                } else if !answered, CommandLine.arguments.contains("--fixture-long-question") {
                    result["question"] = [
                        "id": "zone",
                        "text": """
                        A meeting starts in Tokyo on Friday at 11:30 PM and finishes after midnight. \
                        A teammate viewing the same meeting from London sees only Friday.

                        Should each person see the meeting on their local calendar day, or should all \
                        participants see the date selected by the organizer?
                        Please also cover daylight saving changes.
                        """,
                        "options": [
                            "Universal time for all calendars",
                            "Preserve the organizer’s date even when I travel to another time zone",
                            "Use the time zone configured for the project",
                            "Local time"
                        ]
                    ] as [String: Any]
                } else if !answered {
                    result["question"] = [
                        "id": "zone", "text": "Which time zone should the calendar use?",
                        "options": CommandLine.arguments.contains("--fixture-free-reply")
                            ? [] : ["Universal time", "Local time"]
                    ] as [String: Any]
                }
                if running { result["compaction"] = nil }
            }
            return result
        }
    }
#endif
