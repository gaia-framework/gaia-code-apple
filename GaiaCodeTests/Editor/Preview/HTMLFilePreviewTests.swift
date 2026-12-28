import WebKit
import XCTest
@testable import GaiaCode

final class HTMLFilePreviewTests: XCTestCase {
    func testDistinguishesAnAppShellFromAStaticPageWithScripts() {
        let entry = """
            <!doctype html><html><head>
            <title>Sample</title><style>#app { height: 100% }</style>
            <SCRIPT TYPE='module' src='/src/main.tsx'></SCRIPT>
            </head><body><!-- root --><noscript>Enable JavaScript</noscript><div id="app"></div></body></html>
            """
        XCTAssertTrue(HTMLFilePreview.needsRuntime(entry))
        XCTAssertTrue(HTMLFilePreview.needsRuntime("<div>Loading…</div><script>mount()</script>"))
        XCTAssertFalse(HTMLFilePreview.needsRuntime("<script async src='stats.js'></script><main>Static text</main>"))
        XCTAssertFalse(HTMLFilePreview.needsRuntime("<img alt='Image'><script>mount()</script>"))
        XCTAssertFalse(HTMLFilePreview.needsRuntime("<script type='application/ld+json'>{}</script>"))
        XCTAssertFalse(HTMLFilePreview.needsRuntime("<!-- <script src='app.js'></script> -->"))
        XCTAssertFalse(HTMLFilePreview.needsRuntime("<div id='app'></div>"))
    }

    @MainActor
    private func waitForPage(_ page: HTMLPreviewPage) async throws {
        for _ in 0..<150 where page.state == .loading {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(page.state, .ready)
    }

    @MainActor
    func testRendersLocalMarkupAndStylesWithScriptsOff() async throws {
        let page = HTMLPreviewPage()
        XCTAssertFalse(page.webView.configuration.websiteDataStore.isPersistent)
        XCTAssertFalse(page.webView.configuration.defaultWebpagePreferences.allowsContentJavaScript)
        page.open("""
            <!doctype html><title>Static preview</title>
            <style>:root { --accent: rgb(5, 25, 45) } h1 { color: var(--accent) }</style>
            <body onload="document.title = 'unexpected'"><h1>Layout</h1>
            <script>document.title = 'unexpected'</script></body>
            """)
        try await waitForPage(page)
        // Test-only inspection. The preview itself never evaluates script.
        let value = try await page.webView.evaluateJavaScript("""
            document.title + ' ' + getComputedStyle(document.querySelector('h1')).color
            """)
        XCTAssertEqual(value as? String, "Static preview rgb(5, 25, 45)")
    }

    @MainActor
    func testLatestSourceWinsAndNavigationStaysInPreview() async throws {
        let page = HTMLPreviewPage()
        page.open("<title>Superseded</title>")
        page.open("<title>Current</title><a href='data:text/html,other'>Other</a>")
        try await waitForPage(page)
        _ = try await page.webView.evaluateJavaScript("document.querySelector('a').click(); true")
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(page.webView.url?.absoluteString, "about:blank")
        XCTAssertEqual(page.webView.title, "Current")
        page.open("<title>Intermediate</title>")
        page.open("<title>Updated</title>")
        try await waitForPage(page)
        XCTAssertEqual(page.webView.title, "Updated")
    }
}
