import GaiaSDK
import SwiftUI

/// Merge drafts stay separate from the ordinary editor's protected draft.
struct MergeResolutionView: View {
    let preview: CodeMergePreview
    let expired: Bool
    let back: () -> Void
    let close: () -> Void
    let save: (String, UUID) async throws -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var resolution = ""
    @State private var original: Source?
    @State private var replace: Source?
    @State private var confirming = false
    @State private var discard = false
    @State private var busy = false
    @State private var unconfirmed = false
    @State private var inspect: Source?
    @State private var reference = Source.theirs
    @State private var conflict: CodeMergeConflict?

    private enum Source: String, Identifiable, CaseIterable {
        case base = "Base"
        case ours = "Current"
        case theirs = "Incoming"
        case merged = "Auto merge"
        var id: String { rawValue }
        func text(_ preview: CodeMergePreview) -> String {
            switch self {
            case .base: preview.base
            case .ours: preview.ours
            case .theirs: preview.theirs
            case .merged: preview.merged
            }
        }
    }

    private var edited: Bool {
        guard let original else { return false }
        return !original.text(preview).utf8.elementsEqual(resolution.utf8)
    }

    private var canSave: Bool {
        !busy && !unconfirmed && !expired && original != nil && preview.canSave(resolution)
    }

    private var saveRestriction: LocalizedStringKey {
        if resolution.utf8.elementsEqual(preview.ours.utf8) { return "No change to the current file." }
        if resolution.utf8.count > 256 * 1024 { return "Resolutions must fit within 256 KB." }
        return "Resolve every conflict marker before saving."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: preview.path).font(.headline.monospaced()).lineLimit(2).truncationMode(.middle)
            let count = preview.conflicts == 1 ? "1 conflict" : "\(preview.conflicts) conflicts"
            Label(
                "Source \(preview.mergeRevision.prefix(12)) · \(count)",
                systemImage: preview.conflicts > 0 ? "exclamationmark.triangle" : "checkmark.circle"
            )
            .foregroundStyle(.secondary).font(.callout)
            let actions = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            actions {
                Text("Start with").font(.subheadline)
                Menu(original?.rawValue ?? "Choose version") {
                    ForEach(Source.allCases.filter { $0 != .base }) { source in
                        Button(source.rawValue) {
                            if edited { replace = source } else { select(source) }
                        }
                    }
                }.accessibilityIdentifier("merge.choose")
                if !typeSize.isAccessibilitySize { Spacer() }
                Menu("Inspect", systemImage: "doc.text.magnifyingglass") {
                    ForEach(Source.allCases) { source in Button(source.rawValue) { inspect = source } }
                }
            }.buttonStyle(.bordered).disabled(busy)
            if unconfirmed || expired {
                Label(
                    expired
                        ? "Access expired. Close and pair again."
                        : "Save unconfirmed. Copy any edits to keep, then close and check the file.",
                    systemImage: "exclamationmark.triangle"
                ).font(.callout)
            } else if original != nil, !busy, preview.conflicts > 0,
                let next = CodeMergeConflict(in: resolution)
            {
                Button("Review conflict at line \(next.line)", systemImage: "arrow.triangle.merge") {
                    conflict = next
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("merge.conflict")
            } else if original != nil && !canSave && !busy {
                Text(saveRestriction).foregroundStyle(.secondary).font(.callout)
            }
            if original != nil {
                GeometryReader { area in
                    let wide = area.size.width >= 680 && !typeSize.isAccessibilitySize
                    HStack(alignment: .top, spacing: 12) {
                        if wide {
                            VStack(alignment: .leading, spacing: 8) {
                                Picker("Reference", selection: $reference) {
                                    ForEach([Source.base, .ours, .theirs]) { Text("\($0.rawValue) file").tag($0) }
                                }.pickerStyle(.segmented)
                                ScrollView([.vertical, .horizontal]) {
                                    Text(verbatim: reference.text(preview)).font(.body.monospaced()).textSelection(
                                        .enabled)
                                }
                                .defaultScrollAnchor(.topLeading)
                                .padding(10)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                            }.frame(width: area.size.width * 0.42)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            if wide { Label("Resolution", systemImage: "pencil").font(.headline).frame(minHeight: 30) }
                            SourceEditor(text: $resolution)
                                .accessibilityLabel("Merge resolution")
                                .disabled(busy || expired)
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary).allowsHitTesting(false))
                        }
                    }
                }
            } else {
                ContentUnavailableView(
                    "Choose a starting version", systemImage: "arrow.triangle.merge",
                    description: Text(
                        "Inspect the inputs, choose a version, then edit the result. Only this file can change."))
            }
            if busy { ProgressView("Saving resolution…") }
        }
        .padding()
        .navigationTitle("Resolve file")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(expired || unconfirmed ? "Close" : "Files") {
                    if edited { discard = true } else { leave() }
                }.disabled(busy)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Review save") { confirming = true }.disabled(!canSave)
                    .accessibilityIdentifier("merge.review")
            }
        }
        .interactiveDismissDisabled(edited || busy)
        .confirmationDialog(
            "Replace your edits?", isPresented: Binding(get: { replace != nil }, set: { if !$0 { replace = nil } }),
            titleVisibility: .visible, presenting: replace
        ) { source in
            Button("Use \(source.rawValue)", role: .destructive) { select(source) }
        }
        .confirmationDialog("Discard this resolution?", isPresented: $discard, titleVisibility: .visible) {
            Button("Discard edits", role: .destructive) { leave() }
        }
        .confirmationDialog("Save this resolution?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Save resolution") { Task { await submit() } }
        } message: {
            Text(
                "Replace \(preview.path) in this task using source \(preview.mergeRevision.prefix(12))? Run checks again after saving."
            )
        }
        .sheet(item: $conflict) { block in
            ConflictComparison(block: block, disabled: busy || expired || unconfirmed) { side in
                if let side, !busy, !expired, !unconfirmed, let result = block.resolving(side, in: resolution) {
                    resolution = result
                }
                conflict = nil
            }
        }
        .sheet(item: $inspect) { source in
            VStack(alignment: .leading) {
                HStack {
                    Text(source.rawValue).font(.headline)
                    Spacer()
                    Button("Done") { inspect = nil }
                }
                ScrollView([.horizontal, .vertical]) {
                    Text(verbatim: source.text(preview)).font(.callout.monospaced()).textSelection(.enabled)
                }.defaultScrollAnchor(.topLeading).frame(
                    maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }.padding()
                #if os(macOS)
                    .frame(minWidth: 480, minHeight: 360)
                #endif
        }
    }

    private func leave() { if unconfirmed || expired { close() } else { back() } }
    private func select(_ source: Source) {
        original = source
        resolution = source.text(preview)
    }
    private func submit() async {
        guard canSave else { return }
        busy = true
        defer { busy = false }
        do {
            try await save(resolution, UUID())
            close()
        } catch { unconfirmed = true }
    }
}

/// Keep the choice next to the text it adds. A choice updates the draft, never the checkout.
private struct ConflictComparison: View {
    let block: CodeMergeConflict
    let disabled: Bool
    let select: (CodeMergeConflict.Side?) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    #if os(macOS)
                        HStack {
                            Text("Conflict at line \(block.line)").font(.headline)
                            Spacer()
                            Button("Cancel") { select(nil) }.keyboardShortcut(.cancelAction)
                        }
                    #endif
                    Text("Choose the text to keep in this block. Review and save the file separately.")
                        .font(.callout).foregroundStyle(.secondary)
                    version("Current", text: block.current, side: .current)
                    version("Incoming", text: block.incoming, side: .incoming)
                    DisclosureGroup("Common base") {
                        snippet(block.base)
                    }
                }
                .padding()
            }
            #if os(iOS)
                .navigationTitle("Conflict at line \(block.line)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { select(nil) }
                    }
                }
            #endif
        }
        #if os(macOS)
            .frame(minWidth: 480, idealWidth: 640, minHeight: 380, idealHeight: 540)
        #endif
    }

    private func version(_ title: String, text: String, side: CodeMergeConflict.Side) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            snippet(text)
            Button(side == .current ? "Keep current" : "Use incoming") { select(side) }
                .buttonStyle(.bordered)
                .disabled(disabled)
        }
    }

    @ViewBuilder private func snippet(_ text: String) -> some View {
        if text.isEmpty {
            Text("Empty block · removes these lines").foregroundStyle(.secondary)
        } else {
            Text(verbatim: text)
                .font(.body.monospaced())
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}
