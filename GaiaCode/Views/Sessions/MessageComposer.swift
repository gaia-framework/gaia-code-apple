import GaiaCodeReview
import GaiaSDK
import SwiftUI

enum ComposerIntent {
    case ask, code, queue, steer

    var title: String {
        switch self {
        case .ask: "Ask"
        case .code: "Send task"
        case .queue: "Queue follow-up"
        case .steer: "Steer"
        }
    }

    var prompt: String {
        switch self {
        case .ask: "Ask about these changes"
        case .code: "Describe a change or check to run"
        case .queue: "Queue a follow-up for this task"
        case .steer: "Guide the current task"
        }
    }

    var shortPrompt: String {
        switch self {
        case .ask: "Ask a question"
        case .code: "Describe a task"
        case .queue: "Add to queue"
        case .steer: "Guide this task"
        }
    }

    var hint: String {
        switch self {
        case .ask: "Asking a question won’t change files or interrupt the agent."
        case .code: "The agent can change files and run checks in this session."
        case .queue: "The agent will work on this after the current turn."
        case .steer: "Send guidance to the running task."
        }
    }
}

/// Shared chrome, distinct bindings. Switching mode never repurposes a question as a task.
struct MessageComposer<Options: View>: View {
    @Binding var draft: String
    @FocusState.Binding var focused: Bool
    let active: Bool
    let compact: Bool
    let intent: ComposerIntent
    let canSend: Bool
    var locked = false
    var modelName: String? = nil
    var debugging = false
    var context: CodeSession? = nil
    var voice: (() -> Void)? = nil
    var historyInsertion: UUID? = nil
    var steer: (() -> Void)? = nil
    var canSteer = false
    var media: CodeAttachmentDraft?
    var mediaKinds: Set<CodeAttachment.Kind> = []
    let submit: () -> Void
    @ViewBuilder let options: () -> Options

    private var prefix: String { intent == .ask ? "discussion" : "turn" }
    private var fieldID: String { intent == .ask ? "session.question" : "turn.prompt" }
    private var prompt: String {
        steer != nil && intent == .queue ? "Steer this task or queue a follow-up" : intent.prompt
    }

    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var expanded = false
    @FocusState private var editingLongDraft: Bool

    #if os(macOS)
    private let target: CGFloat = 30
    private let radius: CGFloat = 16
    private let fill = Color(nsColor: .controlBackgroundColor)
    #else
    private let target: CGFloat = 44
    private let radius: CGFloat = 22
    private let fill = Color(uiColor: .secondarySystemBackground)
    #endif

    private var lineLimit: Int {
        if compact { return typeSize.isAccessibilitySize ? 1 : 2 }
        if typeSize.isAccessibilitySize { return focused ? 2 : 3 }
        if focused && width == .compact && steer != nil { return 3 }
        return 6
    }

    @ViewBuilder private var draftField: some View {
        #if os(macOS)
        // Return in a Mac text field can commit and select the entire draft.
        // TextEditor keeps normal multiline and input-method behavior. Size it
        // to the visible lines, then let the editor scroll beyond that limit.
        Text(verbatim: draft + " ")
            .font(.body)
            .lineLimit(1...lineLimit)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hidden()
            .accessibilityHidden(true)
            .overlay(alignment: .topLeading) {
                if draft.isEmpty {
                    Text(prompt)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                Group {
                    if #available(macOS 15, *) {
                        ComposerSelection(draft: draft, insertion: historyInsertion) { selection in
                            TextEditor(text: $draft, selection: selection)
                        }
                    } else {
                        TextEditor(text: $draft)
                            .onChange(of: historyInsertion) {
                                // macOS 14 has no SwiftUI text selection binding.
                                Task { @MainActor in
                                    await Task.yield()
                                    guard focused, let editor = NSApp.keyWindow?.firstResponder as? NSTextView,
                                          editor.string.utf8.elementsEqual(draft.utf8) else { return }
                                    let end = NSRange(location: draft.utf16.count, length: 0)
                                    editor.setSelectedRange(end)
                                    editor.scrollRangeToVisible(end)
                                }
                            }
                    }
                }
                .font(.body)
                .scrollContentBackground(.hidden)
                .focused($focused)
                .accessibilityLabel(prompt)
                .accessibilityIdentifier(fieldID)
            }
        #else
        // Retire the responder on submission. Disabling a focused multiline
        // field while dismissing the iPad keyboard can repeatedly reclaim focus.
        if locked {
            Text(verbatim: draft)
                .foregroundStyle(.secondary)
                .lineLimit(1...lineLimit)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            // Keep the full spoken label when the call and context controls
            // leave little room for a single-line placeholder at large sizes.
            let brief = typeSize.isAccessibilitySize || compact
            ComposerSelection(draft: draft, insertion: historyInsertion) { selection in
                TextField(prompt, text: $draft, selection: selection,
                          prompt: Text(brief ? shortPrompt : prompt), axis: .vertical)
            }
            .textFieldStyle(.plain)
            .font(.body)
            .lineLimit(1...lineLimit)
            // Let the history scroll instead of clipping half of a newly
            // inserted line as the software keyboard takes up space.
            .fixedSize(horizontal: false, vertical: !compact && !typeSize.isAccessibilitySize && intent != .ask)
            .focused($focused)
            .accessibilityIdentifier(fieldID)
        }
        #endif
    }

    private var shortPrompt: String {
        steer != nil && intent == .queue ? "Steer or queue" : intent.shortPrompt
    }

    var body: some View {
        VStack(spacing: 0) {
            if !expanded { attachmentTray }
            HStack(alignment: .bottom, spacing: 0) {
                if !expanded { attachmentPicker }
                draftField
                    .codeImagePaste(media, kinds: mediaKinds,
                                    enabled: active && focused && !locked && !expanded && intent != .steer)
                    .accessibilityHint(steer != nil && intent == .queue
                        ? "Steer guides the current task. Queue starts a follow-up after it finishes."
                        : intent.hint)
                    .disabled(locked)
                    .padding(.leading, media == nil || intent == .steer ? 10 : 2)
                    .padding(.trailing, compact ? 0 : 10)
                    .padding(.vertical, compact ? 5 : 8)
                    .frame(maxWidth: .infinity, minHeight: compact ? target : target - 4, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { if !locked { focused = true } }
                #if os(iOS)
                if let voice, width == .compact && !compact { callButton(voice) }
                if width == .compact, let context {
                    CodeContextIndicator(session: context) { if !compact { focused = false } }
                }
                if !compact && focused && width == .compact && intent != .ask { hideKeyboard }
                if !compact && width == .compact && steer != nil { expand }
                #endif
                if compact {
                    if intent != .ask { options().frame(maxWidth: 220) }
                    hideKeyboard
                    submitActions
                }
            }
            if !compact {
                HStack(spacing: 2) {
                    options()
                    Spacer(minLength: 0)
                    if width != .compact, let context {
                        CodeContextIndicator(session: context) { if !compact { focused = false } }
                    }
                    if let voice, width != .compact { callButton(voice) }
                    #if os(iOS)
                    if focused && (width != .compact || intent == .ask) { hideKeyboard }
                    #endif
                    if width != .compact || steer == nil { expand }
                    submitActions
                }
            }
        }
        .padding(6)
        .background(fill, in: RoundedRectangle(cornerRadius: radius))
        .overlay {
            let edge = focused ? Color.accentColor : Color.secondary
            RoundedRectangle(cornerRadius: radius)
                .strokeBorder(edge.opacity(contrast == .increased ? 0.9 : (focused ? 0.65 : 0.18)),
                              lineWidth: focused || contrast == .increased ? 1.5 : 1)
                .allowsHitTesting(false)
        }
        .privacySensitive()
        .sheet(isPresented: $expanded) { editor }
        .onChange(of: active) { if !active { expanded = false } }
    }

    @ViewBuilder private var attachmentPicker: some View {
        if let media, intent != .steer {
            CodeAttachmentPicker(draft: media, kinds: mediaKinds) {
                focused = false
                editingLongDraft = false
            }
            .frame(width: target, height: target)
            .disabled(locked)
        }
    }

    @ViewBuilder private var attachmentTray: some View {
        if let media {
            CodeAttachmentTray(draft: media, kinds: mediaKinds, queued: intent == .queue, locked: locked)
                .padding(.horizontal, 4)
            if intent == .steer && media.occupied {
                Text("Attachments need a new turn. Wait for this task to finish or remove them to steer.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func callButton(_ open: @escaping () -> Void) -> some View {
        action("Voice call and saved conversation", icon: "headphones") {
            focused = false
            open()
        }
        .accessibilityIdentifier("voice.open")
    }

    private func action(_ title: LocalizedStringKey, icon: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: icon)
                .labelStyle(.iconOnly)
                .font(.body.weight(.medium))
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .frame(width: target, height: target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help(Text(title))
    }

    private var hideKeyboard: some View {
        action("Hide keyboard", icon: "keyboard.chevron.compact.down") { focused = false }
            .accessibilityIdentifier(prefix + ".dismiss")
    }

    private var expand: some View {
        action("Expand composer", icon: "arrow.up.left.and.arrow.down.right") {
            focused = false
            expanded = true
        }
        .accessibilityIdentifier(prefix + ".expand")
    }

    private var sendShortcut: KeyboardShortcut? {
        // Don't send a coding draft while typing in a file, call or terminal.
        active && focused && !expanded ? KeyboardShortcut(.return, modifiers: .command) : nil
    }

    @ViewBuilder private var submitActions: some View {
        if let steer {
            HStack(spacing: 4) {
                if intent == .queue {
                    Button(action: submit) { actionLabel("Queue") }
                        .accessibilityLabel("Queue follow-up")
                        .accessibilityHint(intent.hint)
                        .accessibilityIdentifier("turn.send")
                        .help("Queue a follow-up after this task (⌘Return)")
                        .keyboardShortcut(sendShortcut)
                        .disabled(!canSend)
                }
                Button(action: steer) {
                    actionLabel("Steer")
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                }
                .accessibilityIdentifier("turn.steer")
                .accessibilityHint("Send the draft to the running task with its current settings.")
                .help("Guide the current task without changing the queue")
                .disabled(!canSteer)
            }
            .buttonStyle(.borderless)
            .fixedSize()
        } else if intent != .steer {
            send
        }
    }

    private func actionLabel(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .padding(.horizontal, 9)
            .frame(minWidth: target, minHeight: target)
            .contentShape(Rectangle())
    }

    private var send: some View {
        Button(action: submit) {
            Label(intent.title, systemImage: intent == .queue ? "text.badge.plus" : "arrow.up")
                .labelStyle(.iconOnly)
                .font(.body.weight(.bold))
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .frame(width: target, height: target)
                .foregroundStyle(canSend ? Color.white : Color.secondary)
                .background {
                    Circle().fill(canSend ? Color.accentColor : Color.secondary.opacity(0.14))
                        .padding(target > 32 ? 4 : 1)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(prefix + ".send")
        .help("\(intent.title) (⌘Return)")
        .keyboardShortcut(sendShortcut)
        .disabled(!canSend)
    }

    private var editorTitle: String {
        switch intent {
        case .ask: "Ask about this session"
        case .code: debugging ? "Code with debugging" : "Code"
        case .queue: "Follow-up"
        case .steer: "Guidance"
        }
    }

    private var editor: some View {
        NavigationStack {
            TextEditor(text: $draft)
                .font(.body)
                .focused($editingLongDraft)
                .codeImagePaste(media, kinds: mediaKinds,
                                enabled: active && editingLongDraft && !locked && intent != .steer)
                .accessibilityLabel(prompt)
                .accessibilityIdentifier(prefix + ".editor")
                .scrollDismissesKeyboard(.interactively)
                .padding()
                .privacySensitive()
                .disabled(locked)
                .safeAreaInset(edge: .bottom) {
                    attachmentTray
                    if let modelName {
                        HStack {
                            attachmentPicker
                            Label(modelName, systemImage: "cpu").lineLimit(1).truncationMode(.middle)
                            Spacer()
                            let count = draft.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count
                            Text("\(count) / \(CodingTurnModel.limit)")
                                .monospacedDigit().foregroundStyle(count > CodingTurnModel.limit ? Color.red : .secondary)
                        }
                        .font(.callout).padding(.horizontal).padding(.bottom, 8)
                    }
                }
                .navigationTitle(editorTitle)
                .onChange(of: intent) { expanded = false }
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Collapse", systemImage: "arrow.down.right.and.arrow.up.left") { expanded = false }
                            #if os(iOS)
                            .labelStyle(.iconOnly)
                            #else
                            .labelStyle(.titleOnly)
                            #endif
                            .help("Collapse and keep draft")
                            .accessibilityIdentifier(prefix + ".collapse")
                    }
                    ToolbarItemGroup(placement: .confirmationAction) {
                        if let steer {
                            Button("Steer") {
                                steer()
                                expanded = false
                            }
                            .disabled(!canSteer)
                            .accessibilityIdentifier("turn.editor.steer")
                        }
                        if intent != .steer {
                            Button(intent.title) {
                                submit()
                                expanded = false
                            }
                            .keyboardShortcut(.return, modifiers: .command)
                            .disabled(!canSend)
                            .accessibilityIdentifier(prefix + ".editor.send")
                        }
                    }
                }
        }
        #if os(macOS)
        .frame(minWidth: 440, idealWidth: 580, minHeight: 280, idealHeight: 420)
        #endif
        .onAppear { editingLongDraft = true }
    }
}

/// Move only on a deliberate history insertion. Normal typing, selection and
/// task refreshes must not move the user's caret.
@available(macOS 15, *)
private struct ComposerSelection<Content: View>: View {
    let draft: String
    let insertion: UUID?
    @ViewBuilder let field: (Binding<TextSelection?>) -> Content
    @State private var selection: TextSelection?

    var body: some View {
        field($selection)
            .onChange(of: insertion) {
                selection = TextSelection(insertionPoint: draft.endIndex)
            }
    }
}

struct ComposerMode: View {
    let asking: Bool
    let switchMode: (() -> Void)?
    @Environment(\.horizontalSizeClass) private var width
    var queued = false
    var debugging = false
    var toggleDebug: (() -> Void)? = nil

    var body: some View {
        Group {
            if switchMode != nil || toggleDebug != nil {
                Menu {
                    if let switchMode {
                        Button("Code · Make changes", systemImage: asking ? "chevron.left.forwardslash.chevron.right" : "checkmark") {
                            if asking { switchMode() }
                        }
                        Button("Ask · No file edits", systemImage: asking ? "checkmark" : "lock") {
                            if !asking { switchMode() }
                        }
                    }
                    if let toggleDebug {
                        Divider()
                        Button(debugging ? "Turn off debugging" : "Allow debugging this turn…",
                               systemImage: debugging ? "checkmark" : "ladybug", action: toggleDebug)
                    }
                } label: { label }
                #if os(macOS)
                .menuStyle(.borderlessButton)
                #else
                .buttonStyle(.plain)
                #endif
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(asking ? "Ask only" : (debugging ? "Code with debugging" : queued ? "Queue follow-up" : "Code"))
                .accessibilityIdentifier(asking ? "discussion.mode" : "turn.mode")
            } else {
                label.foregroundStyle(.secondary)
            }
        }
        .padding(.leading, 6)
        .help(asking ? "Questions don’t change files or interrupt the agent." : "The agent can edit files and run checks.")
    }

    private var label: some View {
        HStack(spacing: 4) {
            if width != .compact || asking {
                Image(systemName: asking ? "lock" : debugging ? "ladybug.fill" : queued ? "clock" : "chevron.left.forwardslash.chevron.right")
            }
            Text(asking ? "Ask only" : debugging ? "Debug" : queued ? "Queue" : "Code").fontWeight(.medium)
            if switchMode != nil || toggleDebug != nil {
                Image(systemName: "chevron.down").font(.caption2.bold())
            }
        }
        .font(.subheadline)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .lineLimit(1)
        .foregroundStyle(debugging ? Color.accentColor : Color.primary)
        #if os(iOS)
        .frame(minWidth: 44, minHeight: 44)
        #else
        .frame(minHeight: 28)
        #endif
        .contentShape(Rectangle())
    }
}
