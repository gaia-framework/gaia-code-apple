import GaiaSDK
import SwiftUI

/// Draw only the capture associated with the current acknowledgement. Never
/// send pointer events to a new viewport using coordinates from the old one.
struct BrowserCanvas: View {
    let tab: BrowserTab
    let snapshot: CodeDebugger
    let viewport: CodeBrowserViewport
    let visible: Bool
    @State private var image: CGImage?
    @State private var invalid = false
    @State private var decoded: FrameID?
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var drag = CGSize.zero

    private struct FrameID: Equatable {
        let screenshot: String?
        let viewport: CodeBrowserViewport
    }
    private var frameID: FrameID { FrameID(screenshot: snapshot.screenshot, viewport: viewport) }
    private var zoom: CGFloat { min(4, max(1, tab.zoom * pinch)) }
    private var ready: Bool {
        visible && decoded == frameID && !invalid && tab.model.canClick
    }
    private var page: String {
        guard let text = snapshot.page, !text.isEmpty else { return "Browser preview" }
        return text
    }

    var body: some View {
        GeometryReader { proxy in
            let frame = BrowserFrame(
                viewport: viewport, size: proxy.size, zoom: zoom,
                pan: CGSize(width: tab.offset.width + drag.width, height: tab.offset.height + drag.height)
            )
            ZStack {
                Color.secondary.opacity(0.08)
                if invalid {
                    ContentUnavailableView("Couldn’t display the page", systemImage: "photo",
                                           description: Text("Use Capture page to try again."))
                } else if let image {
                    Image(decorative: image, scale: 1).resizable()
                        .frame(width: frame.bounds.width, height: frame.bounds.height)
                        .position(x: frame.bounds.midX, y: frame.bounds.midY)
                } else {
                    ProgressView("Preparing capture…")
                }
                if tab.model.resizing {
                    Label("Resizing…", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.caption).padding(8).background(.regularMaterial, in: Capsule())
                        .frame(maxHeight: .infinity, alignment: .top).padding(8)
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { tap in
                guard ready, let point = frame.point(tap.location) else { return }
                tab.model.click(x: point.x, y: point.y)
            })
            .simultaneousGesture(DragGesture(minimumDistance: 8)
                .updating($drag) { value, state, _ in
                    if zoom > 1 { state = value.translation }
                }
                .onEnded { value in
                    if zoom > 1 {
                        let panned = BrowserFrame(viewport: viewport, size: proxy.size, zoom: zoom,
                            pan: CGSize(width: tab.offset.width + value.translation.width,
                                        height: tab.offset.height + value.translation.height))
                        tab.offset = CGSize(width: panned.bounds.midX - proxy.size.width / 2,
                                            height: panned.bounds.midY - proxy.size.height / 2)
                    } else if ready, let scroll = frame.scroll(at: value.startLocation, translation: value.translation) {
                        tab.model.input(scroll)
                    }
                })
            .simultaneousGesture(MagnifyGesture()
                .updating($pinch) { value, state, _ in state = value.magnification }
                .onEnded { value in
                    tab.zoom = min(4, max(1, tab.zoom * value.magnification))
                    if tab.zoom == 1 { tab.resetZoom() }
                })
            #if os(macOS)
            .background {
                BrowserWheel { point, delta in
                    guard ready, let scroll = frame.scroll(at: point, translation: delta) else { return }
                    tab.model.input(scroll)
                }
            }
            #endif
            // Keep Tab and modified shortcuts in the native focus chain.
            // Forward navigation keys only when the capture owns focus.
            .focusable(tab.model.canInput)
            .onKeyPress(phases: .down) { press in
                guard press.modifiers.intersection([.command, .control, .option, .shift]).isEmpty,
                      ready && tab.model.canInput else { return .ignored }
                let key: String
                switch press.key {
                case .return: key = "Enter"
                case .space: key = "Space"
                case .leftArrow: key = "ArrowLeft"
                case .rightArrow: key = "ArrowRight"
                case .upArrow: key = "ArrowUp"
                case .downArrow: key = "ArrowDown"
                case .pageUp: key = "PageUp"
                case .pageDown: key = "PageDown"
                case .home: key = "Home"
                case .end: key = "End"
                default: return .ignored
                }
                return tab.model.input(.key(key)) ? .handled : .ignored
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Browser preview")
            .accessibilityValue(Text(verbatim: page))
            .accessibilityIdentifier("browser.preview")
            .accessibilityActions {
                if tab.model.canRefresh {
                    Button("Capture page") { tab.model.refresh() }
                }
                if tab.model.canInput {
                    Button("Next field") { tab.model.input(.key("Tab")) }
                    Button("Previous field") { tab.model.input(.key("Shift+Tab")) }
                    Button("Activate field") { tab.model.input(.key("Enter")) }
                }
            }
            .accessibilityScrollAction { edge in
                guard ready && tab.model.canInput else { return }
                let dx = min(1200, viewport.width * 3 / 4)
                let dy = min(1200, viewport.height * 3 / 4)
                let delta: (x: Int, y: Int)
                switch edge {
                case .leading: delta = (-dx, 0)
                case .trailing: delta = (dx, 0)
                case .top: delta = (0, -dy)
                case .bottom: delta = (0, dy)
                @unknown default: return
                }
                tab.model.input(.scroll(x: viewport.width / 2, y: viewport.height / 2,
                                        deltaX: delta.x, deltaY: delta.y))
            }
        }
        .task(id: frameID) {
            let id = frameID
            let frame = await BrowserFrame.decode(snapshot)
            guard !Task.isCancelled else { return }
            image = frame
            invalid = frame == nil
            decoded = id
        }
    }
}

#if os(macOS)
/// Observe wheel events only inside this canvas, leaving normal focus, clicks
/// and all keyboard events to SwiftUI.
struct BrowserWheel: NSViewRepresentable {
    let scroll: (CGPoint, CGSize) -> Void

    final class Surface: NSView {
        var scroll: ((CGPoint, CGSize) -> Void)?
        private var monitor: Any?
        override var isFlipped: Bool { true }
        override func hitTest(_: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window, window.isKeyWindow,
                      !self.isHiddenOrHasHiddenAncestor, event.modifierFlags.intersection([.control, .command]).isEmpty
                else { return event }
                let location = self.convert(event.locationInWindow, from: nil)
                guard self.visibleRect.contains(location) else { return event }
                let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 24
                self.scroll?(location, CGSize(width: event.scrollingDeltaX * scale, height: event.scrollingDeltaY * scale))
                return nil
            }
        }
    }

    func makeNSView(context _: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context _: Context) { view.scroll = scroll }
}
#endif
