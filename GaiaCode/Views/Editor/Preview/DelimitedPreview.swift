import SwiftUI

/// Keep the original fields as text. No inference, formula evaluation or header removal.
struct DelimitedTable: Sendable {
    enum ReadError: Error { case tooLarge, invalidQuotes, invalidDelimiter }
    let id = UUID()
    let rows: [[String]]
    let columnCount: Int
    let truncated: Bool

    static func columnName(_ index: Int) -> String {
        var column = index + 1
        var name = ""
        while column > 0 {
            column -= 1
            name.insert(Character(UnicodeScalar(65 + column % 26)!), at: name.startIndex)
            column /= 26
        }
        return name
    }

    // Bound input and grid size separately. A small file can contain many empty fields.
    init(source: String, delimiter: Character) throws {
        guard delimiter == "," || delimiter == "\t", let separator = delimiter.asciiValue else {
            throw ReadError.invalidDelimiter
        }
        let limit = 4 * 1_024 * 1_024
        let bytes = Array(source.utf8.prefix(limit + 1))
        guard bytes.count <= limit else { throw ReadError.tooLarge }
        var index = bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
        var records: [[String]] = []
        var width = 0
        var clipped = false
        var field = [UInt8]()
        while index < bytes.count {
            try Task.checkCancellation()
            guard records.count < 5000 else { clipped = true; break }
            var row = [String]()
            while true {
                field.removeAll(keepingCapacity: true)
                var quoted = index < bytes.count && bytes[index] == 34
                if quoted { index += 1 }
                while index < bytes.count {
                    let byte = bytes[index]
                    if byte == 34 {
                        guard quoted else { throw ReadError.invalidQuotes }
                        index += 1
                        if index == bytes.count || bytes[index] != 34 {
                            quoted = false
                            break
                        }
                    } else if !quoted && (byte == separator || byte == 10 || byte == 13) {
                        break
                    }
                    field.append(byte)
                    index += 1
                }
                guard !quoted else { throw ReadError.invalidQuotes }
                if row.count < 128 { row.append(String(decoding: field, as: UTF8.self)) }
                else { clipped = true }
                if index == bytes.count { break }
                let next = bytes[index]
                index += 1
                if next == separator { continue }
                guard next == 10 || next == 13 else { throw ReadError.invalidQuotes }
                if next == 13 && index < bytes.count && bytes[index] == 10 { index += 1 }
                break
            }
            let newWidth = max(width, row.count)
            guard (records.count + 1) * newWidth <= 100_000 else { clipped = true; break }
            width = newWidth
            records.append(row)
        }
        rows = records
        columnCount = width
        truncated = clipped
    }

    static func read(_ source: String, delimiter: Character) async throws -> Self {
        try Self(source: source, delimiter: delimiter)
    }
}

struct DelimitedPreview: View {
    let source: String
    let delimiter: Character
    @State private var table: DelimitedTable?
    @State private var issue: String?

    var body: some View {
        Group {
            if let issue {
                ContentUnavailableView("Table unavailable", systemImage: "tablecells",
                                       description: Text(issue))
            } else if let table {
                if table.rows.isEmpty {
                    ContentUnavailableView("Empty file", systemImage: "tablecells")
                } else {
                    DelimitedGrid(table: table).id(table.id)
                }
            } else {
                ProgressView("Reading table…")
            }
        }
        .task(id: [source, String(delimiter)]) {
            table = nil
            issue = nil
            do {
                let result = try await DelimitedTable.read(source, delimiter: delimiter)
                guard !Task.isCancelled else { return }
                table = result
            } catch is CancellationError { return }
            catch DelimitedTable.ReadError.tooLarge {
                issue = "This file exceeds the 4 MB table limit. Switch to Source to read it."
            } catch {
                issue = "Check the quotation marks in Source. Quoted fields must end before a separator or line break."
            }
        }
    }
}

private struct DelimitedGrid: View {
    let table: DelimitedTable
    @State private var selectedRow = 0
    @State private var selectedColumn = 0
    @State private var showingValue = false
    @FocusState private var focused: Bool
    @ScaledMetric(relativeTo: .body) private var columnWidth: CGFloat = 148
    @ScaledMetric(relativeTo: .caption) private var numberWidth: CGFloat = 52
    #if os(macOS)
    @ScaledMetric private var rowHeight: CGFloat = 29
    #else
    @ScaledMetric private var rowHeight: CGFloat = 44
    #endif

    private func value(_ row: Int, _ column: Int) -> String {
        let cells = table.rows[row]
        return cells.indices.contains(column) ? cells[column] : ""
    }

    private var address: String { DelimitedTable.columnName(selectedColumn) + String(selectedRow + 1) }
    private var selection: String { value(selectedRow, selectedColumn) }

    var body: some View {
        VStack(spacing: 0) {
            if table.truncated {
                Label("Partial table. Switch to Source for the complete file.", systemImage: "info.circle")
                    .font(.callout).padding(8)
            }
            valueButton
            Divider()
            ScrollViewReader { horizontal in
                ScrollView(.horizontal) {
                    VStack(spacing: 0) {
                        headings
                        Divider()
                        ScrollViewReader { vertical in
                            ScrollView {
                                LazyVStack(spacing: 0) {
                                    ForEach(table.rows.indices, id: \.self) { row in
                                        rowView(row).id("row-\(row)")
                                    }
                                }
                            }
                            .focusable()
                            .focused($focused)
                            .focusEffectDisabled()
                            .onKeyPress(.return) {
                                showingValue = true
                                return .handled
                            }
                            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { key in
                                switch key.key {
                                case .leftArrow: selectedColumn = max(selectedColumn - 1, 0)
                                case .rightArrow: selectedColumn = min(selectedColumn + 1, table.columnCount - 1)
                                case .upArrow: selectedRow = max(selectedRow - 1, 0)
                                case .downArrow: selectedRow = min(selectedRow + 1, table.rows.count - 1)
                                default: return .ignored
                                }
                                return .handled
                            }
                            // A tap may land on the small visible edge of a cell.
                            // Reveal the selection for touch, pointer and keyboard alike.
                            .onChange(of: selectedColumn) {
                                horizontal.scrollTo(DelimitedTable.columnName(selectedColumn))
                            }
                            .onChange(of: selectedRow) {
                                vertical.scrollTo("row-\(selectedRow)")
                            }
                        }
                    }
                    .frame(width: numberWidth + columnWidth * CGFloat(table.columnCount))
                }
            }
        }
        .sheet(isPresented: $showingValue) {
            NavigationStack {
                ScrollView {
                    Text(verbatim: selection.isEmpty ? "Empty cell" : selection)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
                .navigationTitle("Cell \(address)")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showingValue = false }
                    }
                }
            }
            #if os(macOS)
            .frame(minWidth: 320, idealWidth: 480, minHeight: 180, idealHeight: 300)
            #else
            .presentationDetents([.medium, .large])
            #endif
        }
    }

    private var valueButton: some View {
        Button { showingValue = true } label: {
            HStack(spacing: 10) {
                Text(verbatim: address)
                    .font(.callout.monospaced().weight(.semibold))
                    .foregroundStyle(.tint)
                    .fixedSize()
                Divider().frame(height: 18)
                Text(verbatim: selection.isEmpty ? "Empty cell" : String(selection.prefix(256)))
                    .foregroundStyle(selection.isEmpty ? .secondary : .primary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up.left.and.arrow.down.right").foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("table.value")
        .accessibilityHint("Shows the full cell value")
        .help("Show full cell value")
    }

    private var headings: some View {
        HStack(spacing: 0) {
            Image(systemName: "tablecells").frame(width: numberWidth).accessibilityHidden(true)
            ForEach(0..<table.columnCount, id: \.self) { column in
                let name = DelimitedTable.columnName(column)
                Text(verbatim: name)
                    .frame(width: columnWidth, height: rowHeight)
                    .background(Color.accentColor.opacity(selectedColumn == column ? 0.14 : 0))
                    .overlay(alignment: .leading) { Divider() }
                    .id(name)
                    .accessibilityHidden(true)
            }
        }
        .font(.caption.monospaced().weight(.semibold))
        .background(.quaternary.opacity(0.5))
    }

    private func rowView(_ row: Int) -> some View {
        HStack(spacing: 0) {
            Text(verbatim: String(row + 1))
                .font(.caption.monospacedDigit().weight(.medium))
                .frame(width: numberWidth, height: rowHeight)
                .background(Color.accentColor.opacity(selectedRow == row ? 0.14 : 0))
                .background(.quaternary.opacity(0.5))
                .accessibilityHidden(true)
            ForEach(0..<table.columnCount, id: \.self) { column in
                cell(row, column)
            }
        }
        .overlay(alignment: .bottom) { Divider().allowsHitTesting(false) }
    }

    private func cell(_ row: Int, _ column: Int) -> some View {
        let selected = row == selectedRow && column == selectedColumn
        let text = String(value(row, column).prefix(128))
        let id = DelimitedTable.columnName(column) + String(row + 1)
        return Button {
            selectedRow = row
            selectedColumn = column
            focused = true
        } label: {
            Text(verbatim: text)
                .lineLimit(1)
                .padding(.horizontal, 9)
                .frame(width: columnWidth, height: rowHeight, alignment: .leading)
                .contentShape(Rectangle())
                .background(Color.accentColor.opacity(selected ? 0.08 : 0))
                .overlay(alignment: .leading) { Divider() }
                .overlay { if selected { Rectangle().strokeBorder(Color.accentColor, lineWidth: 2) } }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: "\(id), \(text.isEmpty ? "Empty cell" : text)"))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("table.\(id)")
    }
}
