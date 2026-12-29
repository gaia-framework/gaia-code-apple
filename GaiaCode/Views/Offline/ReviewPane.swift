import GaiaCodeReview
import GaiaSDK
import SwiftUI

/// Keep the raw diff offset as the local note key. Source numbers can
/// repeat across files, and deleted lines only have an old-side number.
struct ReviewLocation {
    let id: Int
    let path: String
    let label: String

    init(file: CodePatch.File, row: CodePatch.Line) {
        id = row.id
        if let after = row.after {
            path = file.path
            label = "Line \(after)"
        } else if let before = row.before {
            path = file.previous ?? file.path
            label = "Removed line \(before)"
        } else {
            path = file.path
            label = "Diff line \(row.id + 1)"
        }
    }
}

struct ReviewPane: View {
    let snapshot: ReviewSnapshot
    @Binding var notes: [Int: String]
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var checks = false
    @State private var location: ReviewLocation?
    @State private var search = ""
    @State private var matches: ReviewMatches?
    @FocusState private var finding: Bool
    @State private var expandedDetails = false
    @State private var wrap = true
    @State private var noteOpen = false
    @State private var collapsed = Set<Int>()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                DisclosureGroup(isExpanded: $expandedDetails) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: "\(snapshot.item.branch) · \(snapshot.review.revision.prefix(12))")
                            .font(.caption.monospaced()).textSelection(.enabled)
                        if let message = snapshot.item.message {
                            ScrollView { CodeMessage(message).font(.callout) }.frame(maxHeight: 130)
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(snapshot.item.title).font(.headline).lineLimit(2)
                        Label("\(snapshot.item.repository) · Offline review", systemImage: "doc.text")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal)
            .padding(.top, 8)
            Picker("Review", selection: $checks) {
                Text("Changes").tag(false)
                Text("Checks (\(snapshot.review.checks.count))").tag(true)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            if checks { checksView } else { changes }
        }
        .sheet(isPresented: $noteOpen) { noteView }
    }

    private var checksView: some View {
        List {
            ReviewCheckResults(snapshot.review, context: .imported)
            Text("Open the connected task to check the latest revision or run checks.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var changes: some View {
        VStack(alignment: .leading, spacing: 8) {
            if snapshot.review.truncated {
                Label("Partial diff", systemImage: "exclamationmark.triangle").padding(.horizontal)
            }
            HStack {
                TextField("Find a change", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .focused($finding)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                    #endif
                    .onSubmit { finding = false }
                if !search.isEmpty {
                    Button("Clear search", systemImage: "xmark.circle.fill") { search = "" }
                        .labelStyle(.iconOnly).foregroundStyle(.secondary)
                        .help("Clear search")
                }
                Button(wrap ? "Show full lines" : "Wrap lines", systemImage: wrap ? "arrow.left.and.right" : "return") {
                    wrap.toggle()
                }
                .buttonStyle(.bordered)
                .labelStyle(.iconOnly)
                .accessibilityValue(wrap ? "Wrapped" : "Horizontal scrolling")
                .help(wrap ? "Show full lines" : "Wrap lines")
            }
            .padding(.horizontal)
            let filter = search.isEmpty ? nil : matches
            let results = filter?.files ?? snapshot.patch.files
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if results.isEmpty && (search.isEmpty || filter?.query == search) {
                        if search.isEmpty {
                            ContentUnavailableView("No file changes", systemImage: "doc.on.doc")
                        } else {
                            ContentUnavailableView.search(text: search)
                        }
                    }
                    ForEach(results) { file in
                        Button {
                            if !collapsed.insert(file.id).inserted { collapsed.remove(file.id) }
                        } label: {
                            HStack {
                                Image(systemName: collapsed.contains(file.id) ? "chevron.right" : "chevron.down")
                                Text(verbatim: file.path).lineLimit(2).truncationMode(.middle)
                                Spacer()
                                if !file.lines.isEmpty {
                                    Text("+\(file.additions)").foregroundStyle(.green)
                                    Text("−\(file.removals)").foregroundStyle(.red)
                                }
                            }
                            .font(.callout.weight(.medium)).padding(.horizontal).padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        .accessibilityValue(collapsed.contains(file.id) ? "Collapsed" : "Expanded")
                        .help(file.path)
                        if !collapsed.contains(file.id) {
                            if file.lines.isEmpty {
                                Label("No patch text is available for this file.", systemImage: "doc")
                                    .font(.callout).foregroundStyle(.secondary).padding(.horizontal)
                            }
                            ForEach(filter?.lines[file.id] ?? file.lines) { row in
                                sourceLine(row, file: file)
                            }
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: search) { collapsed.removeAll() }
            .task(id: search) {
                guard !search.isEmpty else { matches = nil; return }
                guard matches?.query != search else { return }
                let patch = snapshot.patch
                let query = search
                let worker = Task.detached(priority: .userInitiated) {
                    try ReviewMatches(in: patch, query: query)
                }
                let result = try? await withTaskCancellationHandler(
                    operation: { try await worker.value }, onCancel: { worker.cancel() })
                if !Task.isCancelled, let result { matches = result }
            }
            Divider()
            let actions = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            actions {
                if let location {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(location.label).font(.caption.weight(.medium))
                        Text(verbatim: location.path).font(.caption.monospaced())
                            .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    .accessibilityElement(children: .combine)
                } else {
                    Text("Select a line to comment").font(.caption).foregroundStyle(.secondary)
                }
                if !typeSize.isAccessibilitySize { Spacer() }
                Button("Review note", systemImage: "text.bubble") { noteOpen = true }
                    .disabled(location == nil).buttonStyle(.bordered)
            }.padding([.horizontal, .bottom])
        }
    }

    private func sourceLine(_ row: CodePatch.Line, file: CodePatch.File) -> some View {
        let gutters = file.gutters
        let selected = location?.id == row.id
        let index = row.id
        let content = snapshot.lines[index]
        return Button {
            finding = false
            location = ReviewLocation(file: file, row: row)
        } label: {
            HStack(alignment: .top, spacing: 6) {
                if gutters != .new {
                    Text(row.before.map(String.init) ?? "").foregroundStyle(.secondary).frame(
                        minWidth: 28, alignment: .trailing)
                }
                if gutters != .old {
                    Text(row.after.map(String.init) ?? "").foregroundStyle(.secondary).frame(
                        minWidth: 28, alignment: .trailing)
                }
                if wrap {
                    Text(verbatim: content).frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ScrollView(.horizontal) {
                        Text(verbatim: content).fixedSize()
                    }
                }
                if notes[index]?.isEmpty == false { Image(systemName: "text.bubble") }
                if selected { Image(systemName: "checkmark") }
            }
            .font(.system(.footnote, design: .monospaced))
            .padding(.horizontal).padding(.vertical, 7)
            .background(selected ? Color.accentColor.opacity(0.2) : tint(content))
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(verbatim: "\(ReviewLocation(file: file, row: row).label), \(content)"))
        .accessibilityValue(notes[index]?.isEmpty == false ? "Has a local note" : "")
        .accessibilityHint("Selects this line for a local note.")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .buttonStyle(.plain)
    }

    private func tint(_ line: String) -> Color {
        if line.hasPrefix("+") { return .green.opacity(0.12) }
        if line.hasPrefix("-") { return .red.opacity(0.12) }
        if line.hasPrefix("@@") { return .blue.opacity(0.12) }
        return .clear
    }

    @ViewBuilder private var noteView: some View {
        if let location {
            let line = location.id
            let revision = snapshot.review.revision
            let draft = notes[line, default: ""]
            let body = "\(snapshot.item.repository) · \(revision) · Diff line \(line + 1)\n\(draft)"
            NavigationStack {
                Form {
                    Section(location.label) {
                        Text(verbatim: location.path).font(.callout.monospaced()).textSelection(.enabled)
                        Text(verbatim: snapshot.lines[line]).lineLimit(5).font(.system(.caption, design: .monospaced))
                    }
                    Section("Local note") {
                        TextField(
                            "What needs to change?",
                            text: Binding(
                                get: { notes[line] ?? "" }, set: { notes[line] = $0 }
                            ), axis: .vertical
                        ).lineLimit(3...10)
                        Text("Notes stay in this window until you close it.").font(.caption).foregroundStyle(.secondary)
                        ShareLink(item: body) { Label("Share note", systemImage: "square.and.arrow.up") }
                            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .formStyle(.grouped)
                .navigationTitle("Review note")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { noteOpen = false }
                    }
                }
            }
            #if os(macOS)
                .frame(width: 500, height: 400)
            #endif
        }
    }
}
