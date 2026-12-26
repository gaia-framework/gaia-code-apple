#if DEBUG
    import SwiftUI
    import GaiaCodeReview
    @testable import GaiaSDK

    struct DocumentsPreview: View {
        @State private var panes = SessionPanes()
        @State private var visibility = NavigationSplitViewVisibility.detailOnly
        @State private var toolPresented = false
        @State private var preferredWidth = 0.0
        @State private var refreshID = UUID()
        @State private var items: [CodeSession] = []
        private let workspace: CodeWorkspaceClient
        private let catalog: CodeCapabilities

        init() {
            workspace = Self.fixtureWorkspace()
            catalog = try! JSONDecoder().decode(CodeCapabilities.self, from: DocumentsProtocol.capabilities)
        }

        static func fixtureWorkspace(browser: Bool = FixtureBrowser.enabled) -> CodeWorkspaceClient {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [DocumentsProtocol.self]
            let host = browser ? "browser.documents.invalid" : "documents.invalid"
            return try! CodeWorkspaceClient(
                endpoint: URL(string: "https://\(host)/api/v1")!,
                codeToken: "fixture", expiresAt: nil, session: URLSession(configuration: configuration))
        }

        var body: some View {
            if CommandLine.arguments.contains("--fixture-organizer") {
                List {
                    SessionOrganizer(
                        api: workspace.sessions, items: items, projects: true, archive: true,
                        refreshID: refreshID, catalog: catalog, renamed: { items = [$0] }
                    ) { _ in }
                }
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
                ) { _ in }
            } else {
                session
            }
        }

        private var session: some View {
            NavigationStack {
                SessionDetail(
                    workspace: workspace, id: "calendar", catalog: catalog, panes: panes,
                    visibility: $visibility, toolPresented: $toolPresented,
                    preferredWidth: $preferredWidth, refreshID: refreshID,
                    refresh: { refreshID = UUID() }, changed: { _ in })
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
        static var capabilities: Data { capabilities(browser: FixtureBrowser.enabled) }

        static func capabilities(browser: Bool) -> Data {
            let shellGrant = browser ? #","shell":true"# : ""
            return Data("""
            {"enabled":true,"version":1,"canCreate":true,"canReview":true,"sideChat":true,"routines":true,"workflows":true,
             "interactive":true,"questions":true,"renameSessions":true,"draftScope":"fixture-documents-\(scope.uuidString)",
             "targets":[{"id":"app","name":"Calendar","branch":"main","host":"QA","interactive":true\(shellGrant)}]}
            """.utf8)
        }

        private static let samples = SampleDocuments(browserEnabled: false)
        private static let interactive = SampleDocuments(browserEnabled: true)

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            do {
                guard let url = request.url, url.host == "documents.invalid" || url.host == "browser.documents.invalid",
                    let response = HTTPURLResponse(
                        url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])
                else { throw URLError(.badURL) }
                let samples = url.host == "browser.documents.invalid" ? Self.interactive : Self.samples
                let data = try samples.response(for: request, url: url)
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }
    }

    private final class SampleDocuments: @unchecked Sendable {
        private let lock = NSLock()
        private var version = 1
        private let withQuestion = CommandLine.arguments.contains("--fixture-question")
        private var answered = false
        private var title = "Keep meeting dates in local time"
        private var project = "Schedule"
        private var assigned = false
        private var projectVersion = 0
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

        func response(for request: URLRequest, url: URL) throws -> Data {
            lock.lock()
            defer { lock.unlock() }
            let result: [String: Any]
            switch url.lastPathComponent {
            case "capabilities": return DocumentsProtocol.capabilities(browser: browserEnabled)
            case "calendar": result = session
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
                let expectSkip = CommandLine.arguments.contains("--fixture-skip")
                guard reply["questionId"] as? String == "zone", reply.count == 2,
                      expectSkip ? (reply["skip"] as? Bool == true) : (reply["answer"] as? String == "Local time")
                else { throw URLError(.badServerResponse) }
                version += 1
                answered = true
                if CommandLine.arguments.contains("--fixture-lost-answer") {
                    throw URLError(.networkConnectionLost)
                }
                result = session
            case "shell" where browserEnabled && request.httpMethod == "POST":
                result = try browser.respond(Self.payload(request), version: version)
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
            case "side":
                result = ["messages": [
                    ["question": "Why did Friday’s meeting move to Saturday?",
                     "answer": "The week view grouped meetings by UTC. Your Friday evening call started after midnight UTC."],
                    ["question": "Did the saved meeting time change?",
                     "answer": "No. We only changed how the view groups meetings.\n\n~~~swift\nlet day = Calendar.current.startOfDay(for: date)\n~~~"],
                    ["question": "What did the tests cover?",
                     "answer": "All 12 checks passed across the day, week and month views. See the [test results](report.csv) or [layout report](index.html)."],
                ]]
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

        private func projects(_ request: URLRequest) throws -> [String: Any] {
            if request.httpMethod == "POST" {
                let update = try Self.payload(request)
                guard update["version"] as? Int == projectVersion, update["projectId"] as? String == "schedule"
                else { throw URLError(.badServerResponse) }
                switch update["action"] as? String {
                case "rename":
                    guard let newName = update["name"] as? String else { throw URLError(.badServerResponse) }
                    project = newName
                case "assign" where update["sessionId"] as? String == "calendar":
                    assigned = true
                default:
                    throw URLError(.badServerResponse)
                }
                projectVersion += 1
            }
            let assignment: [String: Any] = ["projectId": "schedule", "sessionId": "calendar", "pinned": false]
            return [
                "version": projectVersion, "items": assigned ? [assignment] : [],
                "projects": [["id": "schedule", "name": project, "pinned": false] as [String: Any]]
            ]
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

        private var session: [String: Any] {
            let diff = """
                diff --git a/Example.swift b/Example.swift
                --- a/Example.swift
                +++ b/Example.swift
                @@ -3,3 +3,3 @@
                 func start(for date: Date) -> Date {
                -    return date
                +    return Calendar.current.startOfDay(for: date)
                 }

                """
            var result: [String: Any] = [
                "id": "calendar", "title": title, "repository": "Calendar",
                "branch": "fix/local-time", "host": "QA", "model": "Standard", "state": "review",
                "updatedAt": "2026-01-01T00:00:00Z", "version": version, "targetId": "app",
                "history": [["prompt": "Fix the week view.", "summary": "Grouped meetings by local day.", "model": "Standard"]],
                "review": [
                    "revision": "sample-\(version)", "diff": diff, "truncated": false,
                    "files": [["path": "Example.swift", "status": "modified"]],
                    "checks": [["name": "Calendar tests", "status": "passed", "output": "12 tests passed."]],
                ] as [String: Any],
            ]
            if withQuestion {
                result["compaction"] = [
                    "state": answered ? "compacted" : "compacting", "at": "2026-01-01T00:00:00Z"
                ]
                if !answered {
                    result["question"] = [
                        "id": "zone", "text": "Which time zone should the calendar use?",
                        "options": ["Universal time", "Local time"]
                    ] as [String: Any]
                }
            }
            return result
        }
    }
#endif
