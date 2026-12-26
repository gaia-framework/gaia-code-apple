import GaiaCodeReview
import SwiftUI

/// Foundation supplies block structure and source lines. Keep the original substrings
/// for page edits so unrelated Markdown (including CRLF and whitespace) stays intact.
struct MarkdownPage: Sendable {
    struct Block: Identifiable, Sendable {
        let id: Int
        var text: AttributedString
        var raw: Substring?
        var heading = 0
        var marker: String?
        var depth = 0
        var quoted = false
        var code = false
        var rule = false
        var table: [[AttributedString]] = []
    }

    let source: String
    var blocks: [Block] = []

    init?(_ source: String) {
        guard source.utf8.count <= 512 * 1024 else { return nil }
        self.source = source
        let lines = source.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r" || $0 == "\r\n" }
        var options = AttributedString.MarkdownParsingOptions()
        options.appliesSourcePositionAttributes = true
        guard var parsed = try? AttributedString(markdown: source, options: options) else { return nil }
        // A repository can contain arbitrary links and images. Preview only their text.
        parsed.link = nil
        parsed.imageURL = nil
        var tableID: Int?
        for (intent, range) in parsed.runs[\.presentationIntent] {
            guard !Task.isCancelled, blocks.count < 5_000 else { return nil }
            let part = parsed[range]
            let spans = part.runs.compactMap(\.markdownSourcePosition)
            var block = Block(id: blocks.count, text: AttributedString(part))
            if let start = spans.first?.startLine, let end = spans.last?.endLine,
               start > 0, end >= start, end <= lines.count {
                block.raw = source[lines[start - 1].startIndex..<lines[end - 1].endIndex]
            }

            var ordinal: Int?
            var cell = 0
            var row = 0
            var inTable = false
            for component in intent?.components ?? [] {
                switch component.kind {
                case .header(let level): block.heading = level
                case .blockQuote: block.quoted = true
                case .codeBlock: block.code = true
                case .thematicBreak: block.rule = true
                case .listItem(let number):
                    if ordinal == nil { ordinal = number }
                    block.depth += 1
                case .orderedList where block.marker == nil: block.marker = "\(ordinal ?? 1)."
                case .unorderedList where block.marker == nil: block.marker = "•"
                case .tableCell(let index): cell = index
                case .tableRow(let index): row = index
                case .table(let columns):
                    // Bound even sparse grids before allocating the missing cells.
                    guard row >= 0, cell >= 0, cell < columns.count,
                          row < 300, (row + 1) * columns.count <= 1_000 else { return nil }
                    if tableID != component.identity {
                        tableID = component.identity
                        blocks.append(Block(id: blocks.count, text: AttributedString()))
                    }
                    let i = blocks.count - 1
                    while blocks[i].table.count <= row {
                        blocks[i].table.append(Array(repeating: AttributedString(), count: columns.count))
                    }
                    blocks[i].table[row][cell] = block.text
                    if let raw = block.raw {
                        let start = blocks[i].raw?.startIndex ?? raw.startIndex
                        guard start <= raw.endIndex else { return nil }
                        blocks[i].raw = source[start..<raw.endIndex]
                    }
                    inTable = true
                default: break
                }
            }
            if !inTable { blocks.append(block) }
        }
    }
}

struct MarkdownBlockEdit {
    let id: Int
    private let prefix: Substring
    private let suffix: Substring
    private(set) var value: String
    var document: String { prefix + value + suffix }

    init?(_ block: MarkdownPage.Block, source: String) {
        guard let raw = block.raw, raw.base.utf8.elementsEqual(source.utf8) else { return nil }
        id = block.id
        let field = block.heading > 0 ? Self.headingText(in: raw, level: block.heading) : raw
        prefix = raw.base[..<field.startIndex]
        suffix = raw.base[field.endIndex...]
        value = String(field)
    }

    /// Keep an ATX heading's indentation, delimiters and padding outside the field.
    /// A literal trailing # (e.g. "C#") belongs to the title.
    private static func headingText(in line: Substring, level: Int) -> Substring {
        let marker = line.drop(while: \.isWhitespace)
        guard marker.prefix(while: { $0 == "#" }).count == level else { return line }
        let content = marker.dropFirst(level)
        guard content.first?.isWhitespace == true else { return line }
        var title = content.drop(while: \.isWhitespace)
        while title.last?.isWhitespace == true { title = title.dropLast() }
        var candidate = title
        while candidate.last == "#" { candidate = candidate.dropLast() }
        if candidate.last?.isWhitespace == true {
            while candidate.last?.isWhitespace == true { candidate = candidate.dropLast() }
            return candidate
        }
        return title
    }

    mutating func replace(with text: String, in latest: String) -> String? {
        guard document.utf8.elementsEqual(latest.utf8) else { return nil }
        value = text
        return document
    }
}

struct MarkdownFilePreview: View {
    let source: String
    var editing: Binding<String>? = nil
    @State private var page: MarkdownPage?
    @State private var unavailable = false
    @State private var active: MarkdownBlockEdit?
    @FocusState private var focused: Bool

    var body: some View {
        ScrollView {
            if unavailable {
                ContentUnavailableView("Preview unavailable", systemImage: "doc.text",
                    description: Text("Open Source to view the entire file."))
            } else if let page {
                if page.blocks.isEmpty {
                    ContentUnavailableView("No visible text", systemImage: "text.alignleft",
                        description: Text("Use Source to edit this document."))
                }
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(page.blocks) { block in
                        HStack(alignment: .top, spacing: 6) {
                            if let editing, active?.id == block.id {
                                editor(for: block, draft: editing)
                            } else {
                                content(block)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if editing != nil, block.raw != nil {
                                    Button {
                                        active = MarkdownBlockEdit(block, source: source)
                                    } label: {
                                        Image(systemName: "pencil").frame(minWidth: 24, minHeight: 24)
                                        #if os(iOS)
                                            .frame(minWidth: 44, minHeight: 44)
                                        #endif
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.borderless)
                                    .disabled(active != nil)
                                    .accessibilityIdentifier("markdown.edit.\(block.id)")
                                    .accessibilityLabel("Edit block \(block.id + 1)")
                                    .help("Edit Markdown for this block")
                                }
                            }
                        }
                        .padding(.top, block.heading > 0 && block.id > 0 ? 10 : 0)
                    }
                }
                .frame(maxWidth: 740, alignment: .leading)
                .padding()
            } else {
                ProgressView("Reading Markdown…").padding()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("markdown.preview")
        .onChange(of: source) {
            if let active, !active.document.utf8.elementsEqual(source.utf8) { self.active = nil }
        }
        .onChange(of: editing != nil) { active = nil }
        .task(id: active == nil ? source : nil) {
            guard active == nil, page?.source.utf8.elementsEqual(source.utf8) != true else { return }
            let job = Task.detached(priority: .userInitiated) { [source] in MarkdownPage(source) }
            let result = await withTaskCancellationHandler(operation: { await job.value }, onCancel: { job.cancel() })
            guard !Task.isCancelled else { return }
            page = result
            unavailable = result == nil
        }
    }

    private func editor(for block: MarkdownPage.Block, draft: Binding<String>) -> some View {
        VStack(alignment: .trailing) {
            TextField("Markdown", text: Binding(get: { active?.value ?? "" }, set: { text in
                guard var edit = active, edit.id == block.id,
                      let next = edit.replace(with: text, in: draft.wrappedValue) else { return }
                active = edit
                draft.wrappedValue = next
            }), axis: .vertical)
            .textFieldStyle(.roundedBorder)
            .font(block.heading > 0 ? font(block) : .body.monospaced())
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            .accessibilityIdentifier("markdown.editor")
            .focused($focused)
            .onAppear { focused = true }
            Button("Done") { active = nil }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("markdown.done")
        }
    }

    @ViewBuilder private func content(_ block: MarkdownPage.Block) -> some View {
        if block.rule {
            Divider()
        } else if !block.table.isEmpty {
            table(block.table)
        } else if block.code, let raw = block.raw,
                  raw.hasPrefix("~~~") || raw.hasPrefix("\u{60}\u{60}\u{60}") {
            CodeMessage(String(raw))
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let marker = block.marker {
                    Text(verbatim: marker).foregroundStyle(.secondary)
                }
                Text(block.text)
                    .font(font(block))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityAddTraits(block.heading > 0 ? .isHeader : [])
            }
            .padding(.leading, CGFloat(max(0, min(block.depth - 1, 5))) * 12 + (block.quoted ? 12 : 0))
            .overlay(alignment: .leading) {
                if block.quoted { Capsule().fill(.tint).frame(width: 3) }
            }
        }
    }

    private func font(_ block: MarkdownPage.Block) -> Font {
        if block.code { return .callout.monospaced() }
        switch block.heading {
        case 0: return .body
        case 1: return .title.bold()
        case 2: return .title2.bold()
        default: return .headline
        }
    }

    private func table(_ rows: [[AttributedString]]) -> some View {
        ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(rows.indices, id: \.self) { i in
                    GridRow {
                        ForEach(rows[i].indices, id: \.self) { j in
                            Text(rows[i][j]).font(i == 0 ? .headline : .body)
                                .textSelection(.enabled)
                                .frame(maxWidth: 280, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(8)
                        }
                    }
                    .background(.quaternary.opacity(i == 0 ? 0.55 : 0))
                    if i + 1 < rows.count { Divider().gridCellUnsizedAxes(.horizontal) }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
        }
    }
}
