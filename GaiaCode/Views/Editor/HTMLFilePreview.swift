import SwiftUI
import WebKit

struct HTMLFilePreview: View {
    let source: String
    @StateObject private var page = HTMLPreviewPage()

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
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
#else
private struct HTMLPreviewSurface: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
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

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // A superseded load can still send this callback after a new one starts.
        let initial = state == .loading && action.targetFrame?.isMainFrame == true &&
            action.navigationType == .other && action.request.url?.absoluteString == "about:blank"
        decisionHandler(initial ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        completionHandler(nil)
    }

    #if os(iOS)
    func webView(_ webView: WKWebView, contextMenuConfigurationForElement elementInfo: WKContextMenuElementInfo,
                 completionHandler: @escaping (UIContextMenuConfiguration?) -> Void) {
        completionHandler(nil)
    }
    #endif

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if self.navigation === navigation { state = .ready }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if self.navigation === navigation { state = .failed }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if self.navigation === navigation { state = .failed }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { state = .failed }
}
