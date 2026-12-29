import SwiftUI

/// One state per open document, never shared between authorizations or windows.
/// Keep the native text system so undo retains its ranges, selection and typing groups.
@MainActor
final class SourceEditorState {
    fileprivate var identity = UUID()
    fileprivate var buffer: SourceEditorBuffer?
    fileprivate weak var owner: SourceEditorMount?
    fileprivate var invalidated = false

    #if os(iOS)
    func dismissKeyboard() {
        if buffer?.isFirstResponder == true { buffer?.resignFirstResponder() }
    }
    #endif

    /// Cut off callbacks immediately, even if SwiftUI is still removing the view.
    func deactivate() {
        identity = UUID()
        owner?.detach()
    }

    /// This state must not be mounted again after its document closes or expires.
    func invalidate() {
        invalidated = true
        deactivate()
        buffer?.clear()
        buffer = nil
    }
}

struct SourceEditor: View {
    @Binding var text: String
    var editable = true
    var state: SourceEditorState? = nil

    var body: some View {
        NativeSourceEditor(text: $text, editable: editable, state: state)
            .id(state?.identity)
    }
}

/// A delegate belongs to exactly one mount, not to a reusable SwiftUI slot.
/// A late update or dismantle from a prior mount cannot change the current binding.
@MainActor
final class SourceEditorMount: NSObject {
    private let state: SourceEditorState
    var binding: Binding<String>?

    init(_ state: SourceEditorState?) {
        self.state = state ?? SourceEditorState()
    }

    var buffer: SourceEditorBuffer? { state.owner === self ? state.buffer : nil }

    func attach(_ make: () -> SourceEditorBuffer) -> SourceEditorBuffer? {
        guard !state.invalidated else { return nil }
        state.owner?.detach()
        if state.buffer == nil { state.buffer = make() }
        state.owner = self
        return state.buffer
    }

    func detach() {
        binding = nil
        guard let buffer else { return }
        state.owner = nil
        buffer.detach()
    }
}

extension NSRange {
    /// NSTextView and UITextView index UTF-16. A page edit may shorten the file
    /// or move a surrogate pair or combining sequence across the old caret.
    func clamped(to source: String) -> NSRange {
        let text = source as NSString
        func boundary(_ offset: Int) -> Int {
            offset < text.length ? text.rangeOfComposedCharacterSequence(at: offset).location : text.length
        }
        let start = location == NSNotFound ? 0 : min(location, text.length)
        let end = start + min(length, text.length - start)
        let caret = boundary(start)
        return NSRange(location: caret, length: boundary(end) - caret)
    }
}
