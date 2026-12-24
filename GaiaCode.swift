import GaiaSDK
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

@main
struct GaiaCodeApp: App {
    var body: some Scene {
        WindowGroup("GAIA Code") {
            CodeHome()
                #if os(macOS)
                .frame(minWidth: 760, minHeight: 480)
                #endif
        }
        #if os(macOS)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check Local Agent Status…") {
                    Task { @MainActor in
                        let status = await LocalAgentStatusClient.check()
                        let alert = NSAlert()
                        alert.messageText = "Local Agent"
                        alert.informativeText = status
                        alert.runModal()
                    }
                }
                Button("Check for Local Agent Updates…") {
                    Task { @MainActor in
                        let result = await LocalAgentStatusClient.requestUpdateCheck()
                        let alert = NSAlert()
                        alert.messageText = "Local Agent updates"
                        alert.informativeText = result
                        alert.runModal()
                    }
                }
            }
        }
        #endif
    }
}

struct ReviewSnapshot: Identifiable {
    let item: CodeSession
    let review: CodeSession.Review
    let id = UUID()
    let lines: [String]
    let patch: CodePatch

    enum LoadError: Error { case invalid, tooLarge }

    init(data: Data) throws {
        guard data.count <= 1_048_576 else { throw LoadError.tooLarge }
        let decoded = try JSONDecoder().decode(CodeSession.self, from: data)
        guard let review = decoded.review, !review.revision.isEmpty, !decoded.id.isEmpty, decoded.version > 0
        else { throw LoadError.invalid }
        item = decoded
        self.review = review
        lines = review.diff.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        patch = CodePatch(review)
    }

    static func read(_ url: URL) throws -> Self {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw LoadError.invalid
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try Self(data: handle.read(upToCount: 1_048_577) ?? Data())
    }
}

/// Offline reviews stay separate from the paired account and are never uploaded.
struct Workbench: View {
    let onPair: () -> Void
    @State private var snapshots: [ReviewSnapshot] = []
    @State private var selected: UUID?
    @State private var notes: [UUID: [Int: String]] = [:]
    @State private var importing = false
    @State private var invalid = false

    var body: some View {
        NavigationSplitView {
            List(selection: $selected) {
                Section(snapshots.isEmpty ? "" : "Reviews") {
                    ForEach(snapshots) { snapshot in
                        NavigationLink(value: snapshot.id) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(snapshot.item.title).font(.headline).lineLimit(2)
                                Text("\(snapshot.item.repository) · \(snapshot.item.branch)")
                                    .font(.subheadline).foregroundStyle(.secondary)
                                Text("Version \(snapshot.item.version)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 236, ideal: 282, max: 360)
            .navigationTitle("GAIA Code")
            .overlay {
                if snapshots.isEmpty {
                    ContentUnavailableView {
                        Label("Open a review", systemImage: "doc.badge.plus")
                    } description: {
                        Text("Choose a GAIA Code session JSON file for offline review. Nothing is uploaded.")
                    } actions: {
                        Button("Open file…") { importing = true }.buttonStyle(.borderedProminent)
                        Button("Pair with GAIA", action: onPair)
                    }
                }
            }
            .toolbar {
                Button("Pair with GAIA", systemImage: "link", action: onPair)
                Button("Open review", systemImage: "folder") { importing = true }
                    .keyboardShortcut("o")
            }
        } detail: {
            if let current = snapshots.first(where: { $0.id == selected }) {
                ReviewPane(snapshot: current, notes: Binding(
                    get: { notes[current.id] ?? [:] }, set: { notes[current.id] = $0 }
                )).id(current.id)
            } else {
                ContentUnavailableView("Select a review", systemImage: "doc.text.magnifyingglass",
                    description: Text("Inspect changes and checks, then share a line-specific review note."))
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let value = try ReviewSnapshot.read(result.get())
                snapshots.insert(value, at: 0)
                selected = value.id
            } catch CocoaError.userCancelled {
                return
            } catch { invalid = true }
        }
        .alert("Couldn’t open this review", isPresented: $invalid) {
            Button("OK") {}
        } message: {
            Text("Choose a session JSON file with changes and a revision, up to 1 MiB.")
        }
    }
}

struct ReviewPane: View {
    let snapshot: ReviewSnapshot
    @Binding var notes: [Int: String]
    @State private var checks = false
    @State private var line: Int?
    @State private var search = ""
    @State private var noteOpen = false
    @State private var collapsed = Set<Int>()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Label("Code preview · Offline review", systemImage: "doc.text").font(.caption).foregroundStyle(.secondary)
                Text(snapshot.item.title).font(.title2.bold()).lineLimit(3)
                Label("\(snapshot.item.repository) / \(snapshot.item.branch) · \(snapshot.review.revision.prefix(9))",
                      systemImage: "arrow.triangle.branch").font(.subheadline).foregroundStyle(.secondary)
                if let message = snapshot.item.message {
                    Text(message).font(.callout).lineLimit(4).textSelection(.enabled)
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
            ForEach(snapshot.review.checks.indices, id: \.self) { index in
                let check = snapshot.review.checks[index]
                Section {
                    Label("\(check.name) · \(check.status.capitalized)", systemImage:
                        check.status == "passed" ? "checkmark.circle" : check.status == "failed" ? "xmark.circle" : "questionmark.circle")
                    if let output = check.output {
                        Text(verbatim: output).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                    }
                }
            }
        }
        .overlay {
            if snapshot.review.checks.isEmpty {
                ContentUnavailableView("No checks recorded", systemImage: "checkmark.circle")
            }
        }
    }

    private var changes: some View {
        VStack(alignment: .leading, spacing: 8) {
            if snapshot.review.truncated {
                Label("Partial diff", systemImage: "exclamationmark.triangle").padding(.horizontal)
            }
            TextField("Find a change", text: $search).textFieldStyle(.roundedBorder).padding(.horizontal)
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
        return Button { line = index } label: {
            HStack(alignment: .top, spacing: 6) {
                if gutters != .new {
                    Text(row.before.map(String.init) ?? "").foregroundStyle(.secondary).frame(minWidth: 28, alignment: .trailing)
                }
                if gutters != .old {
                    Text(row.after.map(String.init) ?? "").foregroundStyle(.secondary).frame(minWidth: 28, alignment: .trailing)
                }
                Text(verbatim: content).frame(maxWidth: .infinity, alignment: .leading)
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
                        TextField("What needs to change?", text: Binding(
                            get: { notes[line] ?? "" }, set: { notes[line] = $0 }
                        ), axis: .vertical).lineLimit(3...10)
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
