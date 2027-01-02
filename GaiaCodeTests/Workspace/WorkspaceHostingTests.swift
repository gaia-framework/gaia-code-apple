#if os(macOS)
    import AppKit
    import GaiaCodeReview
    import GaiaSDK
    import SwiftUI
    import XCTest

    @testable import GaiaCode

    /// Render only the isolated view under test. Never take a desktop screenshot.
    @MainActor
    final class WorkspaceHostingTests: XCTestCase {
        func testDebuggerAndRebaseFitMacWindow() async throws {
            let shell = try JSONDecoder().decode(
                CodeShell.self,
                from: Data(
                    """
                    {"id":"lease","sequence":4,"revision":"tree","output":"","dap":true,
                     "debug":{"state":"paused","path":"src/example.py","runtime":"python","line":3,"reason":"breakpoint",
                     "output":"Example","breakpoints":[3],"frames":[{"name":"example","path":"src/example.py","line":3}],
                     "variables":[{"name":"count","value":"2"}]}}
                    """.utf8))
            try await render(
                "Debugger",
                content: DebuggerControls(lease: shell, ready: true, send: { _ in
                    XCTFail("Hosting must not send commands")
                }).padding())
            let advanced = try JSONDecoder().decode(
                CodeShell.self,
                from: Data(
                    """
                    {"id":"shell","sequence":4,"revision":"tree","output":"","dap":true,
                     "adapters":[{"id":"typescript","label":"TypeScript","extensions":[".ts",".mts",".cts"],
                                  "features":["threads","watches","conditional","tests"],"modes":["run","test"]},
                                 {"id":"browser","label":"Chromium","extensions":[".tsx",".html"],
                                  "features":["browser"],"modes":["run"]}]}
                    """.utf8))
            try await render(
                "Adapter picker",
                content: DebuggerControls(lease: advanced, ready: true, send: { _ in
                    XCTFail("Opening a new launch profile cannot start a program")
                }).padding())
            let preview = try JSONDecoder().decode(
                CodeRebasePreview.self,
                from: Data(
                    """
                    {"base":"abc","head":"def","target":"012","commits":2,"ready":false,
                     "conflicts":[{"id":"one","kind":"rename","paths":["a.txt","b.txt"]}]}
                    """.utf8))
            let model = RebaseViewModel(
                load: { preview },
                resolve: { _ in
                    XCTFail("Hosting must not change choices")
                    return preview
                }, apply: { XCTFail("Hosting must not apply") })
            await model.start()
            try await render(
                "Rebase",
                content: NavigationStack {
                    RebaseView(model: model, branch: "main", close: {
                        XCTFail("Rendering a preview must not dismiss it")
                    })
                })
            XCTAssertFalse(model.canContinue)
        }

        #if DEBUG
        func testRecoveryFitsNarrowMacWindowWithoutSending() async throws {
            let workspace = try DocumentsPreview.fixtureWorkspace(browser: true)
            let task = try JSONDecoder().decode(CodeSession.self, from: Data("""
            {"id":"calendar","title":"Calendar","state":"failed","version":2,"repository":"Example",
             "branch":"main","host":"QA","model":"fixture","updatedAt":"now","targetId":"calendar",
             "attentionReason":"failure","failure":{"phase":"verification","outcome":"incomplete",
               "retryCheck":true,"id":"one","revision":"saved"},
             "review":{"revision":"saved","diff":"+entry","checks":[],"truncated":false}}
            """.utf8))
            let capabilities = try JSONDecoder().decode(CodeCapabilities.self, from: Data("""
            {"version":1,"enabled":true,"canCreate":true,"canReview":true,"actions":["rerun"],
             "failureRecovery":true,"targets":[{"id":"calendar","name":"Calendar","branch":"main","host":"QA"}]}
            """.utf8))
            XCTAssertTrue(workspace.sessions.allowsReview(.rerun, on: task, capabilities: capabilities))
            XCTAssertTrue(CodingTurnModel.routeAvailable(task, capabilities))
            let untouched = { XCTFail("Rendering must not submit an operation") }
            let recovery = CodeFailureRecovery(task, api: workspace.sessions, catalog: capabilities,
                                               organization: CodeOrganizationViewModel(),
                                               changes: untouched, followUp: untouched, retry: untouched)
            try await render("Retry check", content: recovery.padding(), width: 360, height: 340)
        }

        func testBrowserPreservesStateAcrossWindowLayouts() async throws {
            let workspace = try DocumentsPreview.fixtureWorkspace(browser: true)
            let catalog = try await workspace.sessions.capabilities()
            let session = try await workspace.sessions.detail(id: "calendar")
            let panes = SessionPanes()
            let files = panes.files
            defer { files.invalidate() }
            let refreshID = UUID()
            files.open("index.html")
            await files.load(FilePath("index.html"), workspace: workspace, catalog: catalog,
                             session: session, refreshID: refreshID)
            let entry = try XCTUnwrap(files.current)
            let tab = BrowserTab(entry: entry.model.file.path, saved: entry.model.snapshot)
            files.preview = tab
            files.presentBrowser()
            func detail() -> some View {
                NavigationStack {
                    SessionDetail(workspace: workspace, id: session.id, catalog: catalog, panes: panes,
                                  toolPresented: .constant(false),
                                  preferredWidth: .constant(0), refreshID: refreshID,
                                  refresh: {
                                      // The test drives refreshes through a fixed session snapshot.
                                  }, changed: { _ in
                                      // No session list is mounted beside the browser.
                                  })
                }
                .environment(\.scenePhase, .active)
            }
            let model = tab.model
            panes.select(.side)
            panes.showInspector(canDiscuss: true)
            try await render("Browser beside discussion", content: detail(), width: 1160, height: 740, dark: true,
                             ready: { model.canClick && model.snapshot?.viewport?.width == 568 })
            let lease = try XCTUnwrap(model.lease?.id)
            model.setVisible(true)
            for _ in 0..<40 where !model.canClick { try await Task.sleep(for: .milliseconds(50)) }
            model.click(x: 100, y: 100)
            XCTAssertTrue(model.input(.text("Café 🌱")))
            XCTAssertTrue(model.input(.key("Enter")))
            for _ in 0..<40 where model.busy { try await Task.sleep(for: .milliseconds(50)) }
            panes.select(.changes)
            try await render("Browser full width", content: detail(), width: 780, height: 540, ready: {
                model.canClick && model.snapshot?.viewport?.width == 780
            })
            XCTAssertEqual(model.lease?.id, lease)
            XCTAssertTrue(model.snapshot?.page?.contains("Counter 1 · Text Café 🌱 · Enter") == true)
            model.setVisible(true)
            for _ in 0..<40 where !model.canClick { try await Task.sleep(for: .milliseconds(50)) }
            model.stop()
            for _ in 0..<40 where !model.didStop && files.preview != nil { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertTrue(model.didStop || files.preview == nil)
            XCTAssertFalse(entry.model.dirty)
        }

        func testWorkingFilesStayOpenWhenInspectorCollapses() async throws {
            let workspace = try DocumentsPreview.fixtureWorkspace()
            let catalog = try await workspace.sessions.capabilities()
            let session = try await workspace.sessions.detail(id: "calendar")
            let panes = SessionPanes()
            let files = panes.files
            defer { files.invalidate() }
            let refreshID = UUID()
            for path in ["README.md", "Example.swift"] {
                files.open(path)
                await files.load(FilePath(path), workspace: workspace, catalog: catalog,
                                 session: session, refreshID: refreshID)
                let document = try XCTUnwrap(files.current)
                document.editing = true
                document.model.text += path == "README.md" ? "\n\nVerify both clock changes." : "\n// Check local time."
                await document.draft.flush(document.model)
            }
            let source = try XCTUnwrap(files.current)
            let markdown = try XCTUnwrap(files.document(FilePath("README.md")))
            var loaded = false
            func detail() -> some View {
                NavigationStack {
                    SessionDetail(workspace: workspace, id: session.id, catalog: catalog, panes: panes,
                                  toolPresented: .constant(false),
                                  preferredWidth: .constant(0), refreshID: refreshID,
                                  refresh: {
                                      // A layout change does not replace this fixture's refresh ID.
                                  }, changed: { loaded = $0.id == session.id })
                }
                .environment(\.scenePhase, .active)
            }
            panes.select(.side)
            panes.showInspector(canDiscuss: true)
            try await render("Working files beside chat", content: detail(), width: 1160, height: 740, dark: true,
                             ready: { loaded })
            loaded = false
            files.open("README.md")
            markdown.rendered = true
            panes.select(.changes)
            try await render("Markdown draft in narrow pane", content: detail(), width: 760, height: 540,
                             ready: { loaded })
            XCTAssertTrue(files.current === markdown)
            XCTAssertTrue(markdown.model.text.hasSuffix("Verify both clock changes."))
            XCTAssertTrue(source.model.text.hasSuffix("// Check local time."))
            for document in [source, markdown] where document.draft.saved {
                let removed = await document.draft.remove()
                XCTAssertTrue(removed)
            }
        }

        func testConversationAndPairingAdaptToWindow() async throws {
            try await render("Discussion narrow", content: ConversationPreview(), width: 480, height: 600)
            try await render("Discussion wide", content: ConversationPreview().environment(\.colorScheme, .dark),
                             width: 1060, height: 720, dark: true)
            try await render("Pairing", content: PairingForm { _ in XCTFail("No pairing in this test") },
                             width: 510, height: 380)
            try await render("Welcome", content: Workbench { XCTFail("No pairing in this test") },
                             width: 760, height: 480)
        }
        #endif

        private func render<Content: View>(
            _ name: String, content: Content, width: CGFloat = 760, height: CGFloat = 540, dark: Bool = false,
            ready: () -> Bool = { true }
        ) async throws {
            let view = NSHostingView(
                rootView: content.frame(width: width, height: height).background(Color(nsColor: .windowBackgroundColor)))
            let bounds = NSRect(x: 0, y: 0, width: width, height: height)
            let window = NSWindow(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            for _ in 0..<60 {
                if ready() { break }
                try await Task.sleep(for: .milliseconds(50))
                view.layoutSubtreeIfNeeded()
            }
            XCTAssertTrue(ready(), "Session should finish loading before capturing \(name)")
            try await Task.sleep(for: .milliseconds(180))
            view.layoutSubtreeIfNeeded()
            XCTAssertEqual(view.bounds.size, bounds.size)
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertGreaterThan(data.count, 3000)
            let item = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            item.name = name
            item.lifetime = .keepAlways
            add(item)
        }
    }
#endif
