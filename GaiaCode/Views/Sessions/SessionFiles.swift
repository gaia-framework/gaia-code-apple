import GaiaCodeReview
import GaiaSDK
import SwiftUI

enum DocumentFormat: Equatable {
    case markdown, html, table(Character), source

    init(_ path: String) {
        switch (path as NSString).pathExtension.lowercased() {
        case "md", "mdown", "markdown", "mkd": self = .markdown
        case "html", "htm": self = .html
        case "csv": self = .table(",")
        case "tsv": self = .table("\t")
        default: self = .source
        }
    }

    var icon: String {
        switch self {
        case .markdown: "doc.richtext"
        case .html: "globe"
        case .table: "tablecells"
        case .source: "doc.text"
        }
    }

    @ViewBuilder func preview(_ text: String) -> some View {
        switch self {
        case .markdown: MarkdownFilePreview(source: text)
        case .html: HTMLFilePreview(source: text)
        case .table(let delimiter): DelimitedPreview(source: text, delimiter: delimiter)
        case .source: EmptyView()
        }
    }
}

/// Only navigation state survives tab changes. File bodies belong to the visible
/// view and edits belong to the revision-checked editor.
@MainActor @Observable
final class SessionFiles {
    private(set) var paths: [String] = []
    private(set) var selected: String?
    private var source: Set<String> = []
    private(set) var browser = CodeFileBrowser()
    private var version: Int?

    func prepareBrowser(version: Int) {
        if self.version != version {
            self.version = version
            browser = CodeFileBrowser()
        }
    }

    func open(_ path: String?) {
        if let path, !paths.contains(path) { paths.append(path) }
        selected = path
    }

    func close(_ path: String) {
        guard let index = paths.firstIndex(of: path) else { return }
        paths.remove(at: index)
        source.remove(path)
        if selected == path { selected = index < paths.count ? paths[index] : paths.last }
    }

    func showsSource(_ path: String) -> Bool { source.contains(path) }
    func showSource(_ show: Bool, for path: String) {
        if show { source.insert(path) } else { source.remove(path) }
    }
}

struct FileTabStrip: View {
    let files: SessionFiles
    let browse: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 4) {
            tab(nil)
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: 4) {
                        ForEach(files.paths, id: \.self) { path in tab(path).id(path) }
                    }
                }
                .scrollIndicators(.hidden)
                .onChange(of: files.selected, initial: true) {
                    if let path = files.selected { reader.scrollTo(path, anchor: .center) }
                }
            }
            Button("Open file", systemImage: "plus", action: browse)
                .labelStyle(.iconOnly)
                .help("Open file")
                .accessibilityIdentifier("tabs.open")
                #if os(iOS)
                .buttonStyle(.bordered)
                #endif
        }
    }

    private func tab(_ path: String?) -> some View {
        let selected = files.selected == path
        let name = path.map { ($0 as NSString).lastPathComponent } ?? "Changes"
        return HStack(spacing: 0) {
            Button { files.open(path) } label: {
                HStack(spacing: 5) {
                    if path == nil || !typeSize.isAccessibilitySize {
                        Image(systemName: path.map { DocumentFormat($0).icon } ?? "doc.on.doc")
                    }
                    if path != nil || files.paths.isEmpty {
                        Text(verbatim: name)
                            .lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: typeSize.isAccessibilitySize ? 164 : 142)
                    }
                }
                .padding(.leading, 8).padding(.trailing, path == nil ? 8 : 0)
                .frame(minHeight: hitSize).contentShape(Rectangle())
            }
            .accessibilityLabel(Text(verbatim: path ?? "Changes"))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("tabs.select.\(path ?? "")")
            .help(path ?? "Changes")
            if let path {
                Button { files.close(path) } label: {
                    Image(systemName: "xmark").font(.caption.weight(.medium))
                        .frame(width: hitSize, height: hitSize).contentShape(Rectangle())
                }
                .accessibilityLabel("Close \(path)")
                .accessibilityIdentifier("tabs.close.\(path)")
                .help("Close \(path)")
            }
        }
        .buttonStyle(.plain)
        .font(.callout.weight(selected ? .semibold : .regular))
        .foregroundStyle(selected ? .primary : .secondary)
        .background(selected ? Color.accentColor.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 8))
    }

    private var hitSize: CGFloat {
        #if os(macOS)
        26
        #else
        44
        #endif
    }
}

struct OpenDocument: Identifiable {
    let session: CodeSession
    let file: CodeFile
    var id: String { file.path }
}

struct SessionDocument: View {
    let workspace: CodeWorkspaceClient
    let session: CodeSession
    let path: String
    let files: SessionFiles
    let refreshID: UUID
    let edit: (OpenDocument) -> Void
    @State private var file: CodeFile?
    @State private var failed = false
    @State private var retry = UUID()
    @State private var wrap = true
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            if let file {
                let format = DocumentFormat(path)
                let source = format == .source || files.showsSource(path)
                controls(format, file: file)
                Divider()
                if file.content.isEmpty {
                    ContentUnavailableView("Empty file", systemImage: "doc")
                } else if source {
                    ScrollView(wrap ? .vertical : [.horizontal, .vertical]) {
                        Text(verbatim: file.content)
                            .font(.system(.callout, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                            .accessibilityIdentifier("document.source")
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    format.preview(file.content)
                        .id(file.revision)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            } else if failed {
                ContentUnavailableView {
                    Label("Couldn’t open file", systemImage: "doc.badge.ellipsis")
                } description: {
                    Text("Check your connection and file access, or reopen the file from the latest list.")
                } actions: {
                    Button("Retry") { retry = UUID() }
                }
            } else { ProgressView("Opening file…") }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .privacySensitive()
        .task(id: [retry, refreshID]) {
            // Revalidate on resume without resetting a reader’s scroll position or cell selection.
            failed = false
            do {
                let latest = try await workspace.file(id: session.id, path: path)
                guard !Task.isCancelled else { return }
                if latest.revision != file?.revision || latest.content != file?.content {
                    file = latest
                }
            } catch {
                guard !Task.isCancelled else { return }
                file = nil
                failed = true
            }
        }
    }

    private func controls(_ format: DocumentFormat, file: CodeFile) -> some View {
        HStack(spacing: 10) {
            if format != .source {
                Picker("File view", selection: Binding(
                    get: { files.showsSource(path) },
                    set: { files.showSource($0, for: path) }
                )) {
                    Text("Preview").tag(false)
                    Text("Source").tag(true)
                }
                .labelsHidden().modifier(SessionPickerStyle(compact: typeSize.isAccessibilitySize))
                .frame(maxWidth: 210, alignment: .leading)
            } else {
                Button(wrap ? "Scroll horizontally" : "Wrap lines", systemImage: wrap ? "arrow.left.and.right" : "return") {
                    wrap.toggle()
                }
                .labelStyle(.iconOnly)
                .help(wrap ? "Scroll horizontally" : "Wrap lines")
                Text(verbatim: (path as NSString).lastPathComponent)
                    .font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
            Menu {
                if files.paths.count > 1 {
                    Menu("Open tabs", systemImage: "square.stack") {
                        ForEach(files.paths, id: \.self) { tab in
                            Button { files.open(tab) } label: {
                                Label(tab, systemImage: path == tab ? "checkmark" : DocumentFormat(tab).icon)
                            }
                        }
                    }
                }
                Text(verbatim: path)
                Button("Reload file", systemImage: "arrow.clockwise") { retry = UUID() }
                if format != .source && files.showsSource(path) {
                    Button(wrap ? "Scroll horizontally" : "Wrap lines", systemImage: "return") { wrap.toggle() }
                }
            } label: { Label("File options", systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
            .menuIndicator(.hidden)
            .help("File options")
            Button { edit(OpenDocument(session: session, file: file)) } label: {
                if typeSize.isAccessibilitySize { Label("Edit", systemImage: "pencil").labelStyle(.iconOnly) }
                else { Label("Edit", systemImage: "pencil") }
            }
                .accessibilityIdentifier("document.edit")
                .help("Edit file")
        }
        #if os(iOS)
        .controlSize(.regular)
        .buttonStyle(.bordered)
        #endif
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}
