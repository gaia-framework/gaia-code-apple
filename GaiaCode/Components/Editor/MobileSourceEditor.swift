#if os(iOS)
import SwiftUI
import UIKit

struct NativeSourceEditor: UIViewRepresentable {
    @Binding var text: String
    let editable: Bool
    let state: SourceEditorState?
    @ScaledMetric(relativeTo: .callout) private var pointSize: CGFloat = 14

    func makeCoordinator() -> SourceEditorMount { SourceEditorMount(state) }

    func makeUIView(context: Context) -> UIView {
        let host = MobileEditorHost()
        if let view = context.coordinator.attach(makeBuffer) {
            host.addSubview(view)
            view.delegate = context.coordinator
        }
        return host
    }

    static func dismantleUIView(_ host: UIView, coordinator: SourceEditorMount) {
        coordinator.detach()
    }

    private func makeBuffer() -> SourceEditorBuffer {
        let view = SourceEditorBuffer(usingTextLayoutManager: false)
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
        return view
    }

    func updateUIView(_ host: UIView, context: Context) {
        let mount = context.coordinator
        guard let view = mount.buffer, view.superview === host else { return }
        mount.binding = nil
        let canEdit = editable && context.environment.isEnabled
        mount.applyEditability(canEdit, to: view)
        if view.font?.pointSize != pointSize {
            view.font = .monospacedSystemFont(ofSize: pointSize, weight: .regular)
            view.invalidateNumbers()
        }
        if view.markedTextRange == nil && !view.textStorage.string.utf8.elementsEqual(text.utf8) {
            // A page edit or fresh revision invalidates the native undo ranges.
            view.replaceBuffer(text)
        }
        mount.binding = canEdit ? $text : nil
    }
}

extension SourceEditorMount: UITextViewDelegate {
    func applyEditability(_ editable: Bool, to view: SourceEditorBuffer) {
        guard view.isEditable != editable else { return }
        if !editable && view.isFirstResponder {
            // Setting isEditable resigns first responder. Asking SwiftUI for
            // its next responder inside updateUIView can re-enter the layout
            // graph. Block edits now and let UIKit resign after this update.
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view, self.buffer === view, self.binding == nil else { return }
                view.isEditable = false
            }
        } else {
            view.isEditable = editable
        }
    }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        textView === buffer && binding != nil
    }

    func textViewDidChange(_ textView: UITextView) {
        guard let buffer, textView === buffer, buffer.isEditable, let binding else { return }
        buffer.invalidateNumbers()
        binding.wrappedValue = buffer.textStorage.string
    }
}

private final class MobileEditorHost: UIView {
    override func layoutSubviews() {
        super.layoutSubviews()
        guard !bounds.isEmpty, let view = subviews.first as? SourceEditorBuffer else { return }
        view.frame = bounds
        view.restoreViewport()
    }
}

final class SourceEditorBuffer: UITextView {
    private let history = UndoManager()
    override var undoManager: UndoManager? { history }

    private var viewport: (selection: NSRange, offset: CGPoint)?
    private var gutter: MobileGutter?

    func detach() {
        delegate = nil
        if viewport == nil { viewport = (selectedRange, contentOffset) }
        if isFirstResponder { resignFirstResponder() }
        removeFromSuperview()
    }

    func restoreViewport() {
        guard let viewport else { return }
        self.viewport = nil
        layoutIfNeeded()
        selectedRange = viewport.selection
        let limit = max(-adjustedContentInset.top, contentSize.height - bounds.height + adjustedContentInset.bottom)
        let offset = min(limit, max(-adjustedContentInset.top, viewport.offset.y))
        setContentOffset(CGPoint(x: viewport.offset.x, y: offset), animated: false)
    }

    func replaceBuffer(_ source: String) {
        let selection = viewport?.selection ?? selectedRange
        let position = viewport?.offset ?? contentOffset
        text = source
        history.removeAllActions()
        invalidateNumbers()
        viewport = (selection.clamped(to: source), position)
        superview?.setNeedsLayout()
    }

    func clear() {
        viewport = nil
        text = ""
        history.removeAllActions()
    }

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
    weak var editor: SourceEditorBuffer?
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
