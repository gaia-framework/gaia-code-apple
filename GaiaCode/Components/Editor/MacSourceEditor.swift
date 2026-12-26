#if os(macOS)
import AppKit
import SwiftUI

struct SourceEditor: NSViewRepresentable {
    @Binding var text: String
    var editable = true

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        let view = MacSourceText(frame: .zero)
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
        view.delegate = context.coordinator
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? MacSourceText else { return }
        context.coordinator.binding = $text
        let canEdit = editable && context.environment.isEnabled
        if view.isEditable != canEdit { view.isEditable = canEdit }
        if view.string != text {
            view.anchor = GutterAnchor()
            view.string = text
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var binding: Binding<String>
        init(text: Binding<String>) { binding = text }
        func textDidChange(_ notification: Notification) {
            if let editor = notification.object as? MacSourceText, editor.isEditable {
                editor.anchor = GutterAnchor()
                binding.wrappedValue = editor.string
                editor.needsDisplay = true
            }
        }
    }
}

private final class MacSourceText: NSTextView {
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
