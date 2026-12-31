import GaiaCodeReview
import GaiaSDK
import SwiftUI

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
        if intent == .code, context?.isChat == true { return "Ask a follow-up" }
        return steer != nil && intent == .queue ? "Steer this task or queue a follow-up" : intent.prompt
    }

    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var expanded = false
    @State private var narrowColumn = false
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

    // A split workspace can leave a phone-sized editor even in a regular
    // size class. Keep the same text field mounted while moving actions.
    private var toolsBesideDraft: Bool { width == .compact || narrowColumn }

    private var lineLimit: Int {
        if compact { return typeSize.isAccessibilitySize ? 1 : 2 }
        if typeSize.isAccessibilitySize { return focused ? 2 : 3 }
        if focused && toolsBesideDraft && steer != nil { return 3 }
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
                TextEditor(text: $draft)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                    .accessibilityLabel(prompt)
                    .accessibilityIdentifier(fieldID)
                    .onChange(of: historyInsertion) {
                        // AppKit can restore the previous caret after a SwiftUI
                        // selection change in the same update as the new text.
                        let inserted = draft
                        Task { @MainActor in
                            await Task.yield()
                            guard focused, active, !expanded, !locked,
                                  let editor = NSApp.keyWindow?.firstResponder as? NSTextView,
                                  editor.string.utf8.elementsEqual(inserted.utf8) else { return }
                            let end = NSRange(location: inserted.utf16.count, length: 0)
                            editor.setSelectedRange(end)
                            editor.scrollRangeToVisible(end)
                        }
                    }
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
            let brief = typeSize.isAccessibilitySize || compact || (toolsBesideDraft && steer != nil)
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
                if let voice, toolsBesideDraft && !compact { callButton(voice) }
                if toolsBesideDraft, let context {
                    CodeContextIndicator(session: context) { if !compact { focused = false } }
                }
                #if os(iOS)
                if !compact && focused && toolsBesideDraft && intent != .ask { hideKeyboard }
                #endif
                if !compact && toolsBesideDraft && steer != nil { expand }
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
                    if !toolsBesideDraft, let context {
                        CodeContextIndicator(session: context) { if !compact { focused = false } }
                    }
                    if let voice, !toolsBesideDraft { callButton(voice) }
                    #if os(iOS)
                    if focused && (!toolsBesideDraft || intent == .ask) { hideKeyboard }
                    #endif
                    if !toolsBesideDraft || steer == nil { expand }
                    submitActions
                }
            }
        }
        .padding(6)
        .onGeometryChange(for: Bool.self) { geometry in
            // Reserve room for the mode, model and a pair of text actions.
            geometry.size.width < 300 + 5 * target
        } action: { narrowColumn = $0 }
        .background(fill, in: RoundedRectangle(cornerRadius: radius))
        .overlay {
            let edge = focused ? Color.accentColor : Color.secondary
            let opacity = focused ? 0.65 : 0.18
            RoundedRectangle(cornerRadius: radius)
                .strokeBorder(edge.opacity(contrast == .increased ? 0.9 : opacity),
                              lineWidth: focused || contrast == .increased ? 1.5 : 1)
                .allowsHitTesting(false)
        }
        .privacySensitive()
        .sheet(isPresented: $expanded) { editor }
        .onChange(of: active) { if !active { expanded = false } }
    }

    @ViewBuilder private var attachmentPicker: some View {
        if let media, intent != .steer {
            let picker = CodeAttachmentPicker(draft: media, kinds: mediaKinds) {
                focused = false
                editingLongDraft = false
            }
            .frame(width: target, height: target)
            .disabled(locked)
            #if DEBUG && targetEnvironment(simulator) && os(iOS)
            if FixtureMedia.enabled {
                // Simulators can synchronize the host's clipboard between
                // launch and Paste. Refresh only the synthetic QA fixture.
                picker.simultaneousGesture(TapGesture().onEnded { FixtureMedia.seedClipboard() })
            } else {
                picker
            }
            #else
            picker
            #endif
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
        case .code where context?.isChat == true: "Chat"
        case .code: debugging ? "Code with debugging" : "Code"
        case .queue: steer == nil ? "Follow-up" : "Message"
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
                .safeAreaInset(edge: .bottom) { editorFooter }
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
                    #if os(macOS)
                    // A Mac sheet displays just one confirmation item. Keep
                    // both destinations in that item so neither is dropped.
                    ToolbarItem(placement: .confirmationAction) {
                        HStack { editorActions }.fixedSize()
                    }
                    #else
                    ToolbarItemGroup(placement: .confirmationAction) {
                        editorActions
                    }
                    #endif
                }
        }
        #if os(macOS)
        .frame(minWidth: 440, idealWidth: 580, minHeight: 280, idealHeight: 420)
        #endif
        .onAppear { editingLongDraft = true }
    }

    @ViewBuilder private var editorActions: some View {
        if intent != .steer {
            Button(intent == .queue ? "Queue" : intent.title) {
                submit()
                expanded = false
            }
            .accessibilityLabel(intent.title)
            .accessibilityHint(intent.hint)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!canSend)
            .accessibilityIdentifier(prefix + ".editor.send")
        }
        if let steer {
            Button("Steer") {
                steer()
                expanded = false
            }
            .accessibilityHint("Send the draft to the running task with its current settings.")
            .disabled(!canSteer)
            .accessibilityIdentifier("turn.editor.steer")
        }
    }

    @ViewBuilder private var editorFooter: some View {
        if let modelName {
            VStack(alignment: .leading, spacing: 6) {
                attachmentTray
                HStack {
                    attachmentPicker
                    let title = intent == .queue && steer != nil ? "Queue · \(modelName)" : modelName
                    let model = Label(title, systemImage: "cpu").help(title)
                    let count = draft.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count
                    let counter = Text("\(count) / \(CodingTurnModel.limit)")
                        .monospacedDigit()
                        .foregroundStyle(count > CodingTurnModel.limit ? Color.red : .secondary)
                        .accessibilityLabel("\(count) of \(CodingTurnModel.limit) characters")
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            model.fixedSize()
                            Spacer(minLength: 0)
                            counter.fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            model
                            counter.font(.caption)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .font(.callout)
            }
            .padding(.horizontal).padding(.bottom, 8)
        }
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

    private var mode: (title: LocalizedStringKey, accessibility: LocalizedStringKey, icon: String) {
        if asking { return ("Ask only", "Ask only", "lock") }
        if debugging { return ("Debug", "Code with debugging", "ladybug.fill") }
        if queued { return ("Queue", "Queue follow-up", "clock") }
        return ("Code", "Code", "chevron.left.forwardslash.chevron.right")
    }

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
                .accessibilityLabel(mode.accessibility)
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
                Image(systemName: mode.icon)
            }
            Text(mode.title).fontWeight(.medium)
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
