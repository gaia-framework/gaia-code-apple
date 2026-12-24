import GaiaCodeReview
import GaiaSDK
import SwiftUI

struct ReviewPane: View {
    let snapshot: ReviewSnapshot
    @Binding var notes: [Int: String]
    @State private var checks = false
    @State private var line: Int?
    @State private var search = ""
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
                    .autocorrectionDisabled()
                Button(wrap ? "Show full lines" : "Wrap lines", systemImage: wrap ? "arrow.left.and.right" : "return") {
                    wrap.toggle()
                }
                .buttonStyle(.bordered)
                .labelStyle(.iconOnly)
                .help(wrap ? "Show full lines" : "Wrap lines")
            }
            .padding(.horizontal)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(snapshot.patch.files) { file in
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
                        if !collapsed.contains(file.id) {
                            if file.lines.isEmpty {
                                Label("No patch text is available for this file.", systemImage: "doc")
                                    .font(.callout).foregroundStyle(.secondary).padding(.horizontal)
                            }
                            ForEach(file.lines) { row in
                                if search.isEmpty || row.text.localizedStandardContains(search) {
                                    sourceLine(row, gutters: file.gutters)
                                }
                            }
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: search) { collapsed.removeAll() }
            Divider()
            HStack {
                Text(line.map { "Diff line \($0 + 1)" } ?? "Select a line to comment")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Review note", systemImage: "text.bubble") { noteOpen = true }
                    .disabled(line == nil).buttonStyle(.bordered)
            }.padding([.horizontal, .bottom])
        }
    }

    private func sourceLine(_ row: CodePatch.Line, gutters: CodePatch.Gutters) -> some View {
        let index = row.id
        let content = snapshot.lines[index]
        return Button {
            line = index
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
                if line == index { Image(systemName: "checkmark") }
            }
            .font(.system(.footnote, design: .monospaced))
            .padding(.horizontal).padding(.vertical, 7)
            .background(line == index ? Color.accentColor.opacity(0.2) : tint(content))
            .contentShape(Rectangle())
        }.accessibilityAddTraits(line == index ? .isSelected : []).buttonStyle(.plain)
    }

    private func tint(_ line: String) -> Color {
        if line.hasPrefix("+") { return .green.opacity(0.12) }
        if line.hasPrefix("-") { return .red.opacity(0.12) }
        if line.hasPrefix("@@") { return .blue.opacity(0.12) }
        return .clear
    }

    @ViewBuilder private var noteView: some View {
        if let line {
            let revision = snapshot.review.revision
            let draft = notes[line, default: ""]
            let body = "\(snapshot.item.repository) · \(revision) · Diff line \(line + 1)\n\(draft)"
            NavigationStack {
                Form {
                    Section("Diff line \(line + 1)") {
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
                .toolbar { Button("Done") { noteOpen = false } }
            }
            #if os(macOS)
                .frame(width: 500, height: 400)
            #endif
        }
    }
}
