#if os(iOS)
import SwiftUI
import UIKit

struct SourceEditor: UIViewRepresentable {
    @Binding var text: String
    var editable = true
    @ScaledMetric(relativeTo: .callout) private var pointSize: CGFloat = 14
    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeUIView(context: Context) -> UITextView {
        let view = MobileSourceText(usingTextLayoutManager: false)
        view.accessibilityIdentifier = "source.editor"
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
                guard let view, view.isEditable else { return }
                view.undoManager?.undo()
            }),
            UIBarButtonItem(title: "Redo", image: UIImage(systemName: "arrow.uturn.forward"), primaryAction: UIAction { [weak view] _ in
                guard let view, view.isEditable else { return }
                view.undoManager?.redo()
            }),
            .flexibleSpace(),
            UIBarButtonItem(title: "Find", image: UIImage(systemName: "magnifyingglass"), primaryAction: UIAction { [weak view] _ in
                view?.findInteraction?.presentFindNavigator(showingReplace: false)
            }),
            .flexibleSpace(),
            UIBarButtonItem(title: "Done", primaryAction: UIAction { [weak view] _ in view?.resignFirstResponder() })
        ]
        actions.sizeToFit()
        // Keep UIKit in charge of keyboard movement and rotation, but leave
        // room below the floating controls on newer system toolbars.
        if #available(iOS 26, *) {
            let accessory = UIView(frame: CGRect(x: 0, y: 0, width: actions.bounds.width,
                                                height: actions.bounds.height + 6))
            accessory.autoresizingMask = .flexibleWidth
            actions.autoresizingMask = .flexibleWidth
            accessory.addSubview(actions)
            view.inputAccessoryView = accessory
        } else {
            view.inputAccessoryView = actions
        }
        view.keyboardDismissMode = .interactive
        view.font = .monospacedSystemFont(ofSize: pointSize, weight: .regular)
        view.textContainerInset = .init(top: 10, left: 48, bottom: 12, right: 5)
        view.text = text
        view.installGutter()
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.binding = $text
        let canEdit = editable && context.environment.isEnabled
        if view.isEditable != canEdit { view.isEditable = canEdit }
        if view.font?.pointSize != pointSize {
            view.font = .monospacedSystemFont(ofSize: pointSize, weight: .regular)
            (view as? MobileSourceText)?.invalidateNumbers()
        }
        if view.text != text && view.markedTextRange == nil {
            view.text = text
            (view as? MobileSourceText)?.invalidateNumbers()
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var binding: Binding<String>
        init(text: Binding<String>) { binding = text }
        func textViewDidChange(_ textView: UITextView) {
            guard textView.isEditable else { return }
            (textView as? MobileSourceText)?.invalidateNumbers()
            binding.wrappedValue = textView.text
        }
    }
}

private final class MobileSourceText: UITextView {
    private var gutter: MobileGutter?

    func installGutter() {
        let strip = MobileGutter()
        strip.editor = self
        strip.contentMode = .redraw
        strip.isOpaque = false
        strip.isUserInteractionEnabled = false
        strip.isAccessibilityElement = false
        addSubview(strip)
        gutter = strip
    }

    func invalidateNumbers() {
        gutter?.anchor = GutterAnchor()
        gutter?.setNeedsDisplay()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let gutter else { return }
        // UITextView draws text in tiles. Its own backing layer can be scaled
        // during keyboard changes, so redraw numbers in viewport coordinates.
        let viewport = CGRect(x: bounds.minX, y: bounds.minY,
                              width: textContainerInset.left, height: bounds.height)
        if gutter.frame != viewport || gutter.editorWidth != bounds.width {
            gutter.frame = viewport
            gutter.editorWidth = bounds.width
            gutter.setNeedsDisplay()
        }
    }
}

private final class MobileGutter: UIView {
    weak var editor: MobileSourceText?
    var anchor = GutterAnchor()
    var editorWidth: CGFloat = 0

    override func draw(_ rect: CGRect) {
        guard let editor else { return }
        let size = min(12, editor.font?.pointSize ?? 12)
        let font = UIFont.monospacedDigitSystemFont(ofSize: size, weight: .regular)
        drawNumbers(editor.textStorage.string as NSString, anchor: &anchor,
                    manager: editor.layoutManager, container: editor.textContainer,
                    origin: CGPoint(x: bounds.width, y: editor.textContainerInset.top - editor.bounds.minY),
                    visible: CGRect(origin: .zero, size: editor.bounds.size),
                    attributes: [.font: font, .foregroundColor: UIColor.secondaryLabel],
                    ascender: font.ascender)
    }
}
#endif
