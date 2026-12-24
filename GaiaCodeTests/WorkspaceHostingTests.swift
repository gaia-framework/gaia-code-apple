#if os(macOS)
    import AppKit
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
                    RebaseView(model: model, branch: "main", close: {})
                })
            XCTAssertFalse(model.canContinue)
        }

        private func render<Content: View>(_ name: String, content: Content) async throws {
            let view = NSHostingView(
                rootView: content.frame(width: 760, height: 540).background(Color(nsColor: .windowBackgroundColor)))
            let bounds = NSRect(x: 0, y: 0, width: 760, height: 540)
            let window = NSWindow(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.contentView = view
            await Task.yield()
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
