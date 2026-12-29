import SwiftUI
import WebKit

struct HTMLFilePreview: View {
    let source: String
    @StateObject private var page = HTMLPreviewPage()

    /// A hint for the reader, never permission to run anything. Prefer the
    /// static document when we find content or can't classify the markup.
    nonisolated static func needsRuntime(_ html: String) -> Bool {
        guard html.utf8.count <= 1_048_576, html.range(of: "<script", options: .caseInsensitive) != nil else {
            return false
        }
        let scanner = Scanner(string: html)
        scanner.charactersToBeSkipped = nil
        scanner.caseSensitive = false
        // Shells have very little markup. Bound synchronous work on long documents.
        var remainingTags = 512
        var script = false
        while !scanner.isAtEnd {
            guard remainingTags > 0 else { return false }
            remainingTags -= 1
            if let text = scanner.scanUpToString("<") {
                let visible = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !visible.isEmpty && !["loading", "loading…", "loading..."].contains(visible.lowercased()) {
                    return false
                }
            }
            if scanner.isAtEnd { break }
            if scanner.scanString("<!--") != nil {
                _ = scanner.scanUpToString("-->")
                guard scanner.scanString("-->") != nil else { return false }
                continue
            }
            guard scanner.scanString("<") != nil, let tag = scanner.scanUpToString(">"),
                  scanner.scanString(">") != nil else { return false }
            let name = tag.prefix(while: { !$0.isWhitespace && $0 != "/" }).lowercased()
            switch name {
            case "img", "svg", "canvas", "video", "audio", "picture", "input", "textarea", "button", "select", "hr":
                return false
            case "script", "style", "title", "noscript", "template":
                let content = scanner.scanUpToString("</\(name)")
                if name == "script", !script, isJavaScript(tag) {
                    script = content?.contains(where: { !$0.isWhitespace }) == true
                        || tag.range(of: #"\ssrc\s*="#, options: [.regularExpression, .caseInsensitive]) != nil
                }
                guard scanner.scanString("</\(name)") != nil else { return false }
                _ = scanner.scanUpToString(">")
                guard scanner.scanString(">") != nil else { return false }
            default: break
            }
        }
        return script
    }

    private nonisolated static func isJavaScript(_ tag: String) -> Bool {
        guard let type = tag.range(of: #"\stype\s*=\s*"#, options: [.regularExpression, .caseInsensitive]) else {
            return true
        }
        let value = tag[type.upperBound...].drop(while: { $0 == "'" || $0 == "\"" })
            .prefix(while: { !$0.isWhitespace && $0 != "'" && $0 != "\"" && $0 != ";" }).lowercased()
        return ["", "module", "text/javascript", "application/javascript", "text/ecmascript", "application/ecmascript"]
            .contains(value)
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                HTMLPreviewSurface(webView: page.webView)
                    .opacity(page.state == .ready ? 1 : 0)
                    .accessibilityHidden(page.state != .ready)
                    .allowsHitTesting(page.state == .ready)
                switch page.state {
                case .loading: ProgressView("Opening preview…")
                case .ready: EmptyView()
                case .failed:
                    ContentUnavailableView {
                        Label("Preview unavailable", systemImage: "doc.badge.ellipsis")
                    } description: {
                        Text("View the HTML in Source, or try opening the preview again.")
                    } actions: {
                        Button("Try again") { page.open(source) }
                    }
                }
            }
            Divider()
            Label("Static preview · Scripts and external files are off", systemImage: "lock")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
        }
        .onChange(of: source, initial: true) { page.open(source) }
    }
}

#if os(macOS)
private struct HTMLPreviewSurface: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context _: Context) -> WKWebView { webView }
    func updateNSView(_: WKWebView, context _: Context) {
        // HTMLPreviewPage owns navigation. Reloading on a layout update would lose the scroll position.
    }
}
#else
private struct HTMLPreviewSurface: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context _: Context) -> WKWebView { webView }
    func updateUIView(_: WKWebView, context _: Context) {
        // HTMLPreviewPage owns navigation. Reloading on a layout update would lose the scroll position.
    }
}
#endif

/// Repository content is untrusted. Never give the renderer a workspace URL,
/// an authenticated session, a script bridge or a fallback without blocking rules.
@MainActor
final class HTMLPreviewPage: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    enum State { case loading, ready, failed }
    @Published private(set) var state = State.loading
    let webView: WKWebView
    private var pending: String?
    private var navigation: WKNavigation?
    private var configured = false

    private static let rules = """
    [
        {"trigger":{"url-filter":".*"},"action":{"type":"block"}},
        {"trigger":{"url-filter":"^about:blank$"},"action":{"type":"ignore-previous-rules"}},
        {"trigger":{"url-filter":"^data:"},"action":{"type":"ignore-previous-rules"}}
    ]
    """

    private static let prefix = """
    <!doctype html><meta charset="utf-8">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; base-uri 'none'; form-action 'none'; img-src data:; font-src data:; style-src 'unsafe-inline'">
    <meta http-equiv="X-DNS-Prefetch-Control" content="off">
    <meta name="referrer" content="no-referrer">
    <meta name="viewport" content="width=device-width,initial-scale=1">
    """

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsLinkPreview = false
        #if os(macOS)
        webView.allowsMagnification = true
        webView.setAccessibilityIdentifier("preview.html")
        #else
        webView.accessibilityIdentifier = "preview.html"
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        #endif
    }

    func open(_ source: String) {
        navigation = nil
        webView.stopLoading()
        state = .loading
        if configured { render(source); return }

        let compiling = pending != nil
        pending = source
        guard !compiling else { return }
        guard let store = WKContentRuleListStore.default() else {
            pending = nil
            state = .failed
            return
        }
        store.compileContentRuleList(forIdentifier: "GAIACodeStaticHTML-v1", encodedContentRuleList: Self.rules) { [weak self] rules, _ in
            guard let self, let source = pending else { return }
            pending = nil
            guard let rules else { state = .failed; return }
            webView.configuration.userContentController.add(rules)
            configured = true
            render(source)
        }
    }

    private func render(_ source: String) {
        navigation = webView.loadHTMLString(Self.prefix + source, baseURL: nil)
        if navigation == nil { state = .failed }
    }

    func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // A superseded load can still send this callback after a new one starts.
        let initial = state == .loading && action.targetFrame?.isMainFrame == true &&
            action.navigationType == .other && action.request.url?.absoluteString == "about:blank"
        decisionHandler(initial ? .allow : .cancel)
    }

    func webView(_: WKWebView, runOpenPanelWith _: WKOpenPanelParameters,
                 initiatedByFrame _: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        completionHandler(nil)
    }

    #if os(iOS)
    func webView(_: WKWebView, contextMenuConfigurationForElement _: WKContextMenuElementInfo,
                 completionHandler: @escaping (UIContextMenuConfiguration?) -> Void) {
        completionHandler(nil)
    }
    #endif

    func webView(_: WKWebView, didFinish navigation: WKNavigation!) {
        if self.navigation === navigation { state = .ready }
    }

    func webView(_: WKWebView, didFail navigation: WKNavigation!, withError _: Error) {
        if self.navigation === navigation { state = .failed }
    }

    func webView(_: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError _: Error) {
        if self.navigation === navigation { state = .failed }
    }

    func webViewWebContentProcessDidTerminate(_: WKWebView) { state = .failed }
}
