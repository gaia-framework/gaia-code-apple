#if os(macOS)
import AppKit
import SwiftUI

struct NativeSourceEditor: NSViewRepresentable {
    @Binding var text: String
    let editable: Bool
    let state: SourceEditorState?

    func makeCoordinator() -> SourceEditorMount { SourceEditorMount(state) }

    func makeNSView(context: Context) -> NSView {
        let host = MacEditorHost()
        if let scroll = context.coordinator.attach(makeBuffer) {
            host.addSubview(scroll)
            scroll.editor.delegate = context.coordinator
        }
        return host
    }

    static func dismantleNSView(_ host: NSView, coordinator: SourceEditorMount) {
        coordinator.detach()
    }

    private func makeBuffer() -> SourceEditorBuffer {
        let scroll = SourceEditorBuffer()
        scroll.hasVerticalScroller = true
        let view = scroll.editor
        view.isRichText = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.allowsUndo = true
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        view.textContainerInset = .init(width: 48, height: 10)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.string = text
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ host: NSView, context: Context) {
        let mount = context.coordinator
        guard let scroll = mount.buffer, scroll.superview === host else { return }
        mount.binding = nil
        let view = scroll.editor
        let canEdit = editable && context.environment.isEnabled
        if view.isEditable != canEdit { view.isEditable = canEdit }
        if !view.hasMarkedText() && !view.string.utf8.elementsEqual(text.utf8) {
            scroll.replaceBuffer(text)
        }
        mount.binding = $text
    }
}

extension SourceEditorMount: NSTextViewDelegate {
    func textDidChange(_ notification: Notification) {
        guard let editor = buffer?.editor, notification.object as? NSTextView === editor,
              editor.isEditable, let binding else { return }
        editor.anchor = GutterAnchor()
        binding.wrappedValue = editor.string
        editor.needsDisplay = true
    }
}

private final class MacEditorHost: NSView {
    override func layout() {
        super.layout()
        guard !bounds.isEmpty, let scroll = subviews.first as? SourceEditorBuffer else { return }
        scroll.frame = bounds
        scroll.restoreViewport()
    }
}

final class SourceEditorBuffer: NSScrollView {
    fileprivate let editor = MacSourceText(frame: .zero)
    private var viewport: (selection: [NSValue], offset: CGPoint)?

    func detach() {
        editor.delegate = nil
        if viewport == nil { viewport = (editor.selectedRanges, contentView.bounds.origin) }
        if window?.firstResponder === editor { window?.makeFirstResponder(nil) }
        editor.breakUndoCoalescing()
        removeFromSuperview()
    }

    func restoreViewport() {
        guard let viewport else { return }
        self.viewport = nil
        layoutSubtreeIfNeeded()
        editor.selectedRanges = viewport.selection
        contentView.scroll(to: viewport.offset)
        reflectScrolledClipView(contentView)
    }

    func replaceBuffer(_ source: String) {
        let selection = viewport?.selection.first?.rangeValue ?? editor.selectedRange()
        let position = viewport?.offset ?? contentView.bounds.origin
        editor.string = source
        editor.history.removeAllActions()
        editor.anchor = GutterAnchor()
        viewport = ([NSValue(range: selection.clamped(to: source))], position)
        superview?.needsLayout = true
    }

    func clear() {
        viewport = nil
        editor.string = ""
        editor.history.removeAllActions()
    }
}

private final class MacSourceText: NSTextView {
    let history = UndoManager()
    override var undoManager: UndoManager? { history }
    var anchor = GutterAnchor()

    override func draw(_ dirtyRect: NSRect) {
        // NSTextView clips to its text container. Restore the gutter before drawing.
        NSGraphicsContext.saveGraphicsState()
        super.draw(dirtyRect)
        NSGraphicsContext.restoreGraphicsState()
        guard let layoutManager, let textContainer else { return }
        let numberFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        drawNumbers(string as NSString, anchor: &anchor, manager: layoutManager, container: textContainer,
                    origin: textContainerOrigin, visible: visibleRect,
                    attributes: [.font: numberFont, .foregroundColor: NSColor.secondaryLabelColor],
                    ascender: numberFont.ascender)
    }
}
#endif
