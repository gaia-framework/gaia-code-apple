import SwiftUI

/// The gutter uses the text layout manager's glyph positions. Wrapped visual
/// lines keep the number of their logical source line, even under dynamic type.
#if os(macOS)
import AppKit

struct SourceEditor: NSViewRepresentable {
    @Binding var text: String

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
        if let view = scroll.documentView as? NSTextView, view.string != text { view.string = text }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var binding: Binding<String>
        init(text: Binding<String>) { binding = text }
        func textDidChange(_ notification: Notification) {
            if let editor = notification.object as? MacSourceText {
                binding.wrappedValue = editor.string
                editor.needsDisplay = true
            }
        }
    }
}

private final class MacSourceText: NSTextView {
    override func draw(_ dirtyRect: NSRect) {
        // NSTextView clips to its text container. Restore the gutter before drawing.
        NSGraphicsContext.saveGraphicsState()
        super.draw(dirtyRect)
        NSGraphicsContext.restoreGraphicsState()
        guard let layoutManager, let textContainer else { return }
        drawNumbers(string as NSString, manager: layoutManager, container: textContainer,
                    origin: textContainerOrigin, visible: visibleRect,
                    attributes: [.font: font ?? NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor])
    }
}
#else
import UIKit

struct SourceEditor: UIViewRepresentable {
    @Binding var text: String
    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeUIView(context: Context) -> UITextView {
        let view = MobileSourceText(usingTextLayoutManager: false)
        view.autocapitalizationType = .none
        view.autocorrectionType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.spellCheckingType = .no
        view.isFindInteractionEnabled = true
        let actions = UIToolbar()
        actions.items = [
            UIBarButtonItem(title: "Undo", image: UIImage(systemName: "arrow.uturn.backward"), primaryAction: UIAction { [weak view] _ in
                view?.undoManager?.undo()
            }),
            UIBarButtonItem(title: "Redo", image: UIImage(systemName: "arrow.uturn.forward"), primaryAction: UIAction { [weak view] _ in
                view?.undoManager?.redo()
            }),
            .flexibleSpace(),
            UIBarButtonItem(title: "Find", image: UIImage(systemName: "magnifyingglass"), primaryAction: UIAction { [weak view] _ in
                view?.findInteraction?.presentFindNavigator(showingReplace: false)
            }),
            .flexibleSpace(),
            UIBarButtonItem(title: "Done", primaryAction: UIAction { [weak view] _ in view?.resignFirstResponder() })
        ]
        actions.sizeToFit()
        view.inputAccessoryView = actions
        view.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        view.textContainerInset = .init(top: 10, left: 48, bottom: 12, right: 5)
        view.text = text
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text && view.markedTextRange == nil { view.text = text }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var binding: Binding<String>
        init(text: Binding<String>) { binding = text }
        func textViewDidChange(_ textView: UITextView) {
            binding.wrappedValue = textView.text
            textView.setNeedsDisplay()
        }
        func scrollViewDidScroll(_ scrollView: UIScrollView) { scrollView.setNeedsDisplay() }
    }
}

private final class MobileSourceText: UITextView {
    override func draw(_ rect: CGRect) {
        let context = UIGraphicsGetCurrentContext()
        context?.saveGState()
        super.draw(rect)
        context?.restoreGState()
        drawNumbers(text as NSString, manager: layoutManager, container: textContainer,
                    origin: CGPoint(x: textContainerInset.left, y: textContainerInset.top), visible: bounds,
                    attributes: [.font: font ?? UIFont.systemFont(ofSize: 14), .foregroundColor: UIColor.secondaryLabel])
    }
}
#endif

@MainActor private func drawNumbers(_ text: NSString, manager: NSLayoutManager, container: NSTextContainer,
                                    origin: CGPoint, visible: CGRect, attributes: [NSAttributedString.Key: Any]) {
    let bounds = visible.offsetBy(dx: -origin.x, dy: -origin.y)
    let visibleGlyphs = manager.glyphRange(forBoundingRect: bounds, in: container)
    guard visibleGlyphs.length > 0 else { return }
    let start = manager.characterIndexForGlyph(at: visibleGlyphs.location)
    var index = text.lineRange(for: NSRange(location: start, length: 0)).location
    var number = 1
    text.enumerateSubstrings(in: NSRange(location: 0, length: index), options: [.byLines, .substringNotRequired]) {
        _, _, _, _ in number += 1
    }
    while index < text.length {
        let glyph = manager.glyphIndexForCharacter(at: index)
        guard glyph < NSMaxRange(visibleGlyphs) else { break }
        let rect = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let label = "\(number)" as NSString
        let x = max(0, origin.x - label.size(withAttributes: attributes).width - 5)
        label.draw(at: CGPoint(x: x, y: origin.y + rect.minY), withAttributes: attributes)
        let next = NSMaxRange(text.lineRange(for: NSRange(location: index, length: 0)))
        guard next > index else { break }
        index = next
        number += 1
    }
}
