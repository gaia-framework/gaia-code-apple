#if os(iOS)
import SwiftUI
import UIKit

struct SourceEditor: UIViewRepresentable {
    @Binding var text: String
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
