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
    let browse: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var availableWidth: CGFloat = 0

    private var textWidth: CGFloat {
        let ideal: CGFloat = typeSize.isAccessibilitySize ? 164 : 142
        guard availableWidth > 0 else { return ideal }
        let iconAllowance: CGFloat = typeSize.isAccessibilitySize ? 0 : 26
        return min(ideal, max(56, availableWidth - hitSize - iconAllowance - 12))
    }

    var body: some View {
        HStack(spacing: 4) {
            tab(nil)
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: 4) {
                        ForEach(files.tabs) { path in tab(path.value).id(path) }
                    }
                }
                .scrollIndicators(.hidden)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { availableWidth = $0 }
                .onChange(of: files.active, initial: true) {
                    if let path = files.active { reader.scrollTo(path, anchor: .center) }
                }
            }
            if files.preview != nil {
                Button(action: files.presentBrowser) {
                    Label("Browser", systemImage: "globe")
                        .labelStyle(.iconOnly)
                        .frame(width: hitSize, height: hitSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(files.viewingBrowser ? Color.accentColor.opacity(0.14) : .clear,
                            in: RoundedRectangle(cornerRadius: 8))
                .accessibilityIdentifier("tabs.browser")
                .accessibilityAddTraits(files.viewingBrowser ? .isSelected : [])
                .help("Return to browser")
            }
            Button("Open file", systemImage: "plus", action: browse)
                .labelStyle(.iconOnly)
                .help("Open file")
                .contextMenu {
                    ForEach(files.recent) { path in
                        Button { files.open(path.value) } label: {
                            Label(path.value, systemImage: path == files.active ? "checkmark" : DocumentFormat(path.value).icon)
                        }
                    }
                }
                .accessibilityIdentifier("tabs.open")
                #if os(iOS)
                .buttonStyle(.bordered)
                #endif
        }
    }

    private func tab(_ path: String?) -> some View {
        let key = path.map(FilePath.init)
        let selected = !files.viewingBrowser && files.active == key
        let name = key.map(files.title) ?? "Changes"
        let document = key.flatMap(files.document)
        return HStack(spacing: 0) {
            Button { files.open(path) } label: {
                HStack(spacing: 5) {
                    if let document, document.busy {
                        ProgressView().controlSize(.mini)
                    } else if let document, document.model.needsRefresh || document.draft.warning != nil || document.draft.older != nil {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    } else if document?.hasEdits == true {
                        Circle().fill(.tint).frame(width: 7, height: 7)
                    } else if path == nil || !typeSize.isAccessibilitySize {
                        Image(systemName: path.map { DocumentFormat($0).icon } ?? "doc.on.doc")
                    }
                    if path != nil || files.paths.isEmpty {
                        Text(verbatim: name)
                            .lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: path == nil ? nil : textWidth)
                    }
                }
                .padding(.leading, 8).padding(.trailing, path == nil ? 8 : 0)
                .frame(minHeight: hitSize).contentShape(Rectangle())
            }
            .accessibilityLabel(Text(verbatim: path ?? "Changes"))
            .accessibilityValue(Text(document?.status ?? ""))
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
                .disabled(document?.busy == true)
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
