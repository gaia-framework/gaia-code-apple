#if DEBUG && os(iOS)
    import GaiaSDK
    import SwiftUI

    struct WorkspacePreview: View {
        @State private var result = ""
        @State private var lines = [3]
        @State private var location = 12
        private var shell: CodeShell? {
            try? JSONDecoder().decode(
                CodeShell.self,
                from: Data(
                    """
                    {"id":"preview","revision":"fixture","sequence":3,"output":"ignored","dap":true,
                     "debug":{"state":"paused","runtime":"python","path":"debug.py","line":\(location),
                     "breakpoints":\(lines),"output":"Testing clock","frames":[{"name":"main","path":"debug.py","line":\(location)}],
                     "variables":[{"name":"answer","value":"42"}]}}
                    """.utf8))
        }

        private var projectLease: CodeShell? {
            try? JSONDecoder().decode(
                CodeShell.self,
                from: Data(
                    """
                    {"id":"project","revision":"fixture","sequence":1,"output":"","dap":true,
                     "adapters":[{"id":"browser","label":"Chromium","extensions":[".tsx",".html"],
                        "features":["browser","conditional"],"modes":["run"]}]}
                    """.utf8))
        }

        private var browserLease: CodeShell? {
            try? JSONDecoder().decode(
                CodeShell.self,
                from: Data(
                    """
                    {"id":"browser","revision":"fixture","sequence":5,"output":"","dap":true,
                     "adapters":[{"id":"browser","label":"Chromium","extensions":[".tsx",".html"],
                        "features":["browser","threads","variables","watches","conditional"],"modes":["run"]}],
                     "debug":{"state":"paused","runtime":"browser","path":"index.html",
                        "breakpoints":[],"points":[{"path":"Clock.tsx","line":3,"condition":"ticks > 0"}],
                        "output":"Clock started","threads":[{"id":6,"name":"Main"}],"threadId":6,
                        "frameId":2,"frames":[{"id":2,"name":"Clock","path":"Clock.tsx","line":3}],
                        "variables":[{"name":"clock","value":"Object","reference":10}],
                        "watches":[],"expanded":[]}}
                    """.utf8))
        }

        private static func rebase(_ ready: Bool) throws -> CodeRebasePreview {
            let conflicts = ready ? "[]" : #"[{"id":"one","kind":"rename","paths":["old.swift","new.swift"]}]"#
            return try JSONDecoder().decode(
                CodeRebasePreview.self,
                from: Data(
                    """
                    {"head":"abc","target":"def","base":"old","commits":2,"ready":\(ready),"conflicts":\(conflicts)}
                    """.utf8))
        }
        private let preview = try? JSONDecoder().decode(
            CodeMergePreview.self,
            from: Data(
                """
                {"path":"src/Clock.swift","revision":"blob","mergeRevision":"123456789abc","base":"clock",
                "ours":"current","theirs":"incoming","merged":"<<<<<<< Current\\ncurrent\\n||||||| Base\\nclock\\n=======\\nincoming\\n>>>>>>> Incoming","conflicts":1}
                """.utf8))

        private let guest = try? JSONDecoder().decode(
            CodeExtension.self,
            from: Data(
                """
                {"id":"mobile","targetId":"app","name":"Mobile layout","command":"scan /work/home.html","image":"guest@sha256:demo","revision":"approved"}
                """.utf8))

        var body: some View {
            NavigationStack {
                if CommandLine.arguments.contains("--guest"), let guest {
                    GuestExtensionsView(options: [guest], revision: "123456789abc") { item in
                        guard item == guest else { throw NetworkError.invalidResponse }
                        let mismatch = CommandLine.arguments.contains("--viewport-mismatch")
                        let fits = CommandLine.arguments.contains("--fits")
                        let viewport = mismatch ? 980 : 390
                        let content = mismatch || fits ? viewport : 419
                        return try JSONDecoder().decode(
                            CodeCommandResult.self,
                            from: Data(
                                """
                                {"exitCode":\(fits && !mismatch ? 0 : 1),"output":"{\\"title\\":\\"Clock demo · Test web page\\",\\"viewport\\":\\"phone\\",\\"requestedWidth\\":390,\\"width\\":\(viewport),\\"content\\":\(content),\\"missingAlt\\":0,\\"url\\":\\"file:///work/home.html\\"}",
                                 "session":{"id":"preview","title":"Demo","repository":"Clock","branch":"main","host":"Preview",
                                 "model":"test","state":"review","version":2,"updatedAt":"2026-01-01T00:00:00Z"}}
                                """.utf8))
                    }.padding().navigationTitle("Extensions")
                } else if CommandLine.arguments.contains("--project-launch"), let projectLease {
                    VStack {
                        Text(verbatim: result).accessibilityIdentifier("project.receipt")
                        DebuggerControls(lease: projectLease, ready: true, files: { query, direction, page in
                            try await DocumentsPreview.fixtureWorkspace().filesPage(
                                id: "debugger", query: query, moving: direction, from: page)
                        }, send: { action in
                            if case .start(_, let path, let lines, _, let source) = action {
                                result = "\(path) · \(source ?? path) \(lines)"
                            }
                        })
                    }.padding()
                } else if CommandLine.arguments.contains("--browser-debugger"), let browserLease {
                    VStack {
                        Text(verbatim: result).accessibilityIdentifier("browser.receipt")
                        DebuggerControls(
                            lease: browserLease, ready: true, read: { _ in
                                "export function Clock() {\n  const ticks = 3\n  return ticks\n}"
                            }
                        ) { action in
                            switch action {
                            case .capture: result = "Requested browser capture"
                            case .watch(let path): result = "Watching \(path)"
                            default: break
                            }
                        }
                    }.padding()
                } else if CommandLine.arguments.contains("--debugger"), let shell {
                    VStack {
                        Text(verbatim: "Lines \(lines)").accessibilityIdentifier("debug.receipt")
                        DebuggerControls(lease: shell, ready: true, send: { action in
                            if case .breakpoints(let value) = action { lines = value }
                            if action == .next { location += 1 }
                        })
                    }.padding()
                } else if CommandLine.arguments.contains("--rebase"), result.isEmpty {
                    RebaseView(
                        model: RebaseViewModel(
                            load: { try Self.rebase(false) },
                            resolve: { choices in
                                guard choices == [.init(id: "one", side: .task)] else {
                                    throw NetworkError.invalidResponse
                                }
                                return try Self.rebase(true)
                            }, apply: { result = "Rebased" }), branch: "main", close: {
                                // Keep the result visible for the fixture assertion.
                            })
                } else if !result.isEmpty {
                    Text(verbatim: result).accessibilityIdentifier("merge.receipt")
                } else if let preview {
                    MergeResolutionView(preview: preview, expired: false, back: {
                        // This fixture has no parent editor.
                    }, close: {
                        // Keep the saved resolution on screen for the test.
                    }) { text, _ in
                        result = text
                    }
                }
            }
        }
    }
#endif
