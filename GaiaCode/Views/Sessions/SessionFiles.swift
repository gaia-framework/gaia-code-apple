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

struct FileTabStrip: View {
    let files: SessionFiles
    let available: [InspectorTab]
    let activate: (InspectorTab) -> Void
    let close: (InspectorTab) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var availableWidth: CGFloat = 0
    @ScaledMetric(relativeTo: .callout) private var rowHeight: CGFloat = 26

    private var canBrowse: Bool { available.contains(.files) }

    private var selection: InspectorSelection {
        canBrowse ? files.selection : .tool(available.contains(files.selectedTool) ? files.selectedTool : .changes)
    }

    private var visibleTools: [InspectorTab] {
        let tools = files.tools.filter { available.contains($0) }
        return tools.isEmpty && !canBrowse ? [.changes] : tools
    }

    private var textWidth: CGFloat {
        let ideal: CGFloat = typeSize.isAccessibilitySize ? 164 : 142
        guard availableWidth > 0 else { return ideal }
        return min(ideal, max(56, availableWidth - hitSize - 38))
    }

    var body: some View {
        HStack(spacing: 4) {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 4) {
                        ForEach(visibleTools) { tool in
                            toolTab(tool).id(InspectorSelection.tool(tool))
                        }
                        if canBrowse {
                            ForEach(files.tabs) { path in
                                documentTab(path).id(InspectorSelection.file(path))
                            }
                            if files.preview != nil {
                                browserTab.id(InspectorSelection.browser)
                            }
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                    availableWidth = width
                    reader.scrollTo(selection, anchor: .center)
                }
                .onChange(of: selection, initial: true) {
                    reader.scrollTo(selection, anchor: .center)
                }
            }
            Menu {
                ForEach(available) { tool in
                    Button(tool.rawValue, systemImage: selection == .tool(tool) ? "checkmark" : tool.symbol) { activate(tool) }
                        .accessibilityIdentifier("tabs.add.\(tool.id)")
                }
                if canBrowse && files.preview != nil {
                    Button("App preview", systemImage: files.viewingBrowser ? "checkmark" : "play.rectangle",
                           action: files.presentBrowser)
                }
                if canBrowse && !files.recent.isEmpty {
                    Menu("Open documents", systemImage: "doc.on.doc") {
                        ForEach(files.recent) { path in
                            Button { files.open(path.value) } label: {
                                Label(path.value, systemImage: selection == .file(path) ? "checkmark" : DocumentFormat(path.value).icon)
                            }
                        }
                    }
                }
            } label: {
                Label("Open tab", systemImage: "plus")
                    .labelStyle(.iconOnly)
                    .frame(minWidth: hitSize, minHeight: hitSize)
                    .contentShape(Rectangle())
            }
            .menuIndicator(.hidden)
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Open tab")
            .accessibilityIdentifier("tabs.open")
        }
        // A horizontal scroll view otherwise takes half of a compact editor's height.
        .frame(height: max(hitSize, rowHeight))
    }

    private func toolTab(_ tool: InspectorTab) -> some View {
        let selected = selection == .tool(tool)
        return HStack(spacing: 0) {
            Button { activate(tool) } label: {
                Label(tool.rawValue, systemImage: tool.symbol)
                    .lineLimit(1)
                    .frame(maxWidth: textWidth)
                    .padding(.leading, 8)
                    .frame(minHeight: hitSize)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier(tool == .changes ? "tabs.select." : "tabs.select.\(tool.id)")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help(tool.rawValue)
            closeButton(tool.rawValue) { close(tool) }
        }
        .tabBackground(selected)
    }

    private var browserTab: some View {
        let selected = files.viewingBrowser
        return HStack(spacing: 0) {
            Button(action: files.presentBrowser) {
                Label("App preview", systemImage: "play.rectangle")
                    .lineLimit(1)
                    .frame(maxWidth: textWidth)
                    .padding(.leading, 8)
                    .frame(minHeight: hitSize)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("tabs.browser")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help("Return to the running app")
            closeButton("App preview") { files.closeBrowser() }
        }
        .tabBackground(selected)
    }

    private func closeButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.caption.weight(.medium))
                .frame(width: hitSize, height: hitSize).contentShape(Rectangle())
        }
        .accessibilityLabel("Close \(title)")
        .accessibilityIdentifier("tabs.close.\(title)")
        .help("Close \(title)")
    }

    private func documentTab(_ key: FilePath) -> some View {
        let selected = files.selection == .file(key)
        let path = key.value
        let name = files.title(key)
        let document = files.document(key)
        return HStack(spacing: 0) {
            Button { files.open(path) } label: {
                HStack(spacing: 5) {
                    if let document, document.busy {
                        ProgressView().controlSize(.mini)
                    } else if let document, document.model.needsRefresh || document.draft.warning != nil || document.draft.older != nil {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    } else if document?.hasEdits == true {
                        Circle().fill(.tint).frame(width: 7, height: 7)
                    } else if !typeSize.isAccessibilitySize {
                        Image(systemName: DocumentFormat(path).icon)
                    }
                    Text(verbatim: name)
                        .lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: textWidth)
                }
                .padding(.leading, 8)
                .frame(minHeight: hitSize)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(Text(verbatim: path))
            .accessibilityValue(Text(document?.status ?? ""))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("tabs.select.\(path)")
            .help(path)
            closeButton(path) { files.close(path) }
                .disabled(document?.busy == true)
        }
        .tabBackground(selected)
    }

    private var hitSize: CGFloat {
        #if os(macOS)
        26
        #else
        44
        #endif
    }
}

private extension View {
    func tabBackground(_ selected: Bool) -> some View {
        buttonStyle(.plain)
            .font(.callout.weight(selected ? .semibold : .regular))
            .foregroundStyle(selected ? .primary : .secondary)
            .background(selected ? Color.accentColor.opacity(0.14) : .clear,
                        in: RoundedRectangle(cornerRadius: 8))
    }
}
