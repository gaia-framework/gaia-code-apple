import GaiaSDK
import SwiftUI

/// A PR is always a separate link. Tapping the row opens the corresponding
/// reviewed checkout, never a GitHub action.
struct RepositoryList: View {
    let current: CodeSession
    let api: CodeSessionsClient
    let canNavigate: Bool
    let open: ((CodeSession) -> Void)?
    let changes: () -> Void
    @Binding var presented: Bool

    @State private var root: CodeSession?
    @State private var selection: RepositoryEntry?
    @State private var unavailable = false
    @State private var query = ""
    @State private var reload = UUID()
    @Environment(\.dynamicTypeSize) private var typeSize

    private var entries: [RepositoryEntry]? {
        guard let root else { return nil }
        return RepositoryEntry.group(root: root, current: current)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                if unavailable {
                    HStack {
                        Label("Couldn’t load this session.", systemImage: "exclamationmark.triangle")
                        Spacer()
                        Button("Retry") { reload = UUID() }
                    }.padding(.horizontal)
                }
                if let entries {
                    list(entries)
                } else if !unavailable {
                    ProgressView("Loading repositories…").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle("Repositories")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { presented = false } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 500, idealWidth: 560, minHeight: 340, idealHeight: 420)
        #else
        .presentationBackground(Color(uiColor: .systemGroupedBackground))
        #endif
        .task(id: reload) { await loadGroup() }
        .task(id: selection?.id) { await loadSession() }
        .onChange(of: canNavigate) { if !canNavigate { selection = nil } }
    }

    @ViewBuilder private func list(_ entries: [RepositoryEntry]) -> some View {
        if entries.count > 6 {
            TextField("Search repositories, branches or checks", text: $query)
                .textFieldStyle(.roundedBorder).autocorrectionDisabled().padding(.horizontal)
                .accessibilityIdentifier("code.related.search")
        }
        let filter = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = entries.filter { $0.matches(filter) }
        List(matches) { item in
            row(item)
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                #if os(iOS)
                .listRowInsets(.init(top: 4, leading: 16, bottom: 4, trailing: 16))
                #endif
        }
        .listStyle(.plain)
        .overlay { if matches.isEmpty { ContentUnavailableView.search(text: filter) } }
    }

    private func row(_ item: RepositoryEntry) -> some View {
        let active = item.represents(current)
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Button {
                if active {
                    presented = false
                    changes()
                } else {
                    unavailable = false
                    selection = item
                }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: active ? "checkmark.circle.fill" : "folder")
                        .foregroundStyle(active ? Color.accentColor : Color.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: item.repository).font(.body.weight(.semibold))
                        Text(verbatim: item.host).font(.subheadline).foregroundStyle(.secondary)
                        Text(verbatim: item.branch).font(.caption.monospaced()).lineLimit(2).truncationMode(.middle)
                        Text(item.metadata).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityHint(active ? "View this repository’s changes." : "Open this session.")
            .accessibilityAddTraits(active ? .isSelected : [])
            .accessibilityIdentifier("code.related.open.\(item.id)")
            .buttonStyle(.plain)
            .disabled(!canNavigate || selection != nil)
            if selection?.id == item.id {
                ProgressView().controlSize(.small)
            } else if let url = item.link {
                Link(destination: url) {
                    VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 4) {
                        HStack(spacing: 4) {
                            Text("PR #\(url.lastPathComponent)")
                            Image(systemName: "arrow.up.right").font(.caption)
                        }
                        Text(item.pullState).font(.caption)
                    }.frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("\(item.repository), \(item.pullState) pull request \(url.lastPathComponent)")
                .accessibilityHint("Opens GitHub.")
            }
        }
        .font(.callout)
        .padding(.vertical, 8)
        #if os(macOS)
        .padding(.horizontal, 6)
        #endif
        .listRowBackground(active ? Color.accentColor.opacity(0.10) : Color.clear)
    }

    private func loadGroup() async {
        unavailable = false
        do {
            let result: CodeSession
            if let id = current.parentTaskId {
                result = try await api.detail(id: id)
            } else {
                result = current
            }
            guard !Task.isCancelled, presented else { return }
            root = result
            unavailable = entries == nil
        } catch {
            if !Task.isCancelled { unavailable = true }
        }
    }

    private func loadSession() async {
        guard let chosen = selection else { return }
        do {
            let detail = try await api.detail(id: chosen.id)
            guard !Task.isCancelled, selection?.id == chosen.id else { return }
            selection = nil
            guard canNavigate, presented, chosen.represents(detail),
                  entries?.contains(where: { $0.represents(detail) }) == true else {
                unavailable = true
                return
            }
            presented = false
            open?(detail)
        } catch {
            guard !Task.isCancelled else { return }
            selection = nil
            unavailable = true
        }
    }
}
