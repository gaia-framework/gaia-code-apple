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
