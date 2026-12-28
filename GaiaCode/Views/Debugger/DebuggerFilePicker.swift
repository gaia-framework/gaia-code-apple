import GaiaSDK
import SwiftUI

/// Hold a single server page and opaque cursor. Neither source nor paths are persisted.
struct DebuggerFilePicker: View {
    typealias LoadPage = @MainActor (String, CodeFilePage.Direction, CodeFilePage?) async throws -> CodeFilePage
    let title: String
    let extensions: [String]
    let selected: String
    let load: LoadPage
    let choose: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var query = ""
    @State private var page: CodeFilePage?
    @State private var direction = CodeFilePage.Direction.first
    @State private var attempt = UUID()
    @State private var failed = false
    @State private var loading = false

    private var search: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    static func compatible(_ paths: [String], extensions: [String]) -> [String] {
        paths.filter { path in
            CodeDebugger.validPath(path) && (extensions.isEmpty || extensions.contains(where: path.hasSuffix))
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if search.utf16.count > CodeFilePage.queryLimit {
                    Text("Use a shorter search.")
                } else if loading {
                    ProgressView("Searching files…")
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .listRowBackground(Color.clear)
                } else if failed {
                    Text("Can’t load files for this snapshot. Check your connection and the reviewed revision.")
                    Button("Try again") { request(.first) }
                } else if let page, page.query == search, phase == .active {
                    let matches = Self.compatible(page.paths, extensions: extensions)
                    if matches.isEmpty {
                        Text(page.hasNext || page.hasPrevious
                            ? "No compatible files on this page. Search by folder or file extension."
                            : "No compatible files. Try a different search.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(matches, id: \.self) { path in
                        Button {
                            choose(path)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    if let slash = path.lastIndex(of: "/") {
                                        Text(verbatim: String(path[path.index(after: slash)...]))
                                        Text(verbatim: String(path[..<slash]))
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.secondary)
                                    } else {
                                        Text(verbatim: path)
                                    }
                                }
                                .font(.callout.monospaced().weight(.medium))
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                                if selected == path {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: path))
                        .accessibilityAddTraits(selected == path ? .isSelected : [])
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) {
                if let page, phase == .active, page.query == search, page.hasPrevious || page.hasNext {
                    HStack {
                        Button("Previous page", systemImage: "chevron.left") { request(.previous) }
                            .disabled(!page.hasPrevious)
                        Spacer()
                        Text("Page \(page.number)").monospacedDigit()
                        Spacer()
                        Button("Next page", systemImage: "chevron.right") { request(.next) }
                            .disabled(!page.hasNext)
                    }
                    .disabled(loading)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.bordered)
                    #if os(iOS)
                    .controlSize(.large)
                    #endif
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .background(.bar)
                }
            }
            .navigationTitle(title)
            #if os(iOS)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search repository files")
            .navigationBarTitleDisplayMode(.inline)
            .textInputAutocapitalization(.never)
            #else
            .searchable(text: $query, prompt: "Search repository files")
            #endif
            .autocorrectionDisabled()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .privacySensitive()
        .onChange(of: search) { request(.first) }
        .onChange(of: phase) { request(.first) }
        .task(id: attempt) { [attempt] in await fetch(attempt) }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 420)
        #endif
    }

    private func request(_ direction: CodeFilePage.Direction) {
        if direction == .first { page = nil }
        self.direction = direction
        attempt = UUID()
    }

    private func fetch(_ requestID: UUID) async {
        guard requestID == attempt, !Task.isCancelled else { return }
        failed = false
        defer { if attempt == requestID { loading = false } }
        guard phase == .active, search.utf16.count <= CodeFilePage.queryLimit else { return }
        loading = true
        do {
            if direction == .first, !search.isEmpty { try await Task.sleep(for: .milliseconds(300)) }
            try Task.checkCancellation()
            let result = try await load(search, direction, page)
            guard requestID == attempt, !Task.isCancelled, phase == .active, result.query == search else { return }
            page = result
        } catch {
            guard requestID == attempt, !Task.isCancelled else { return }
            page = nil
            failed = true
        }
    }
}
