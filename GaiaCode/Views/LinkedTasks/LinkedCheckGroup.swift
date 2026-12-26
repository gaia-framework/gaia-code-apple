import GaiaSDK
import SwiftUI

struct LinkedCheckGroup: View {
    let model: LinkedTasksViewModel
    let open: (CodeSession) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var expanded = false
    @State private var confirmForget = false
    @State private var operation: Task<Void, Never>?

    private var group: CheckGroupModel { model.group }
    private var saved: Bool { !group.saved.isEmpty }
    private var rows: [CodeSession] { model.choices }
    private var title: String {
        saved ? "Saved check group · \(group.saved.count)" : "Check a group of tasks"
    }

    var body: some View {
        GroupBox {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(saved
                        ? "Resume retries the original requests only for reviews that haven’t changed."
                        : "Choose 2–8 reviews. Checks run independently in pairs. No files or prompts are shared.")
                        .font(.callout).foregroundStyle(.secondary)
                    choices
                    if !group.visible(in: rows) {
                        Label("Some tasks are outside this filter. Show all active tasks or load older sessions.",
                              systemImage: "line.3.horizontal.decrease.circle")
                            .font(.callout)
                    }
                    controls
                    if group.busy {
                        ProgressView(group.message).controlSize(.small)
                    } else if !group.message.isEmpty {
                        Text(group.message).font(.callout).accessibilityIdentifier("batch.status")
                    }
                    if group.needsRefresh {
                        Button("Refresh linked tasks", systemImage: "arrow.clockwise") {
                            perform(refresh: false) { await model.refresh() }
                        }
                    }
                }
                .padding(.top, 10)
                .disabled(model.busy || model.loading)
            } label: {
                Label(title, systemImage: "checklist").font(.headline)
                    .accessibilityIdentifier("batch.title")
            }
        }
        .onDisappear { operation?.cancel() }
        .confirmationDialog("Forget this check group?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Forget group", role: .destructive) { perform { await group.forget() } }
        } message: {
            Text("Running tasks continue. You won’t be able to resume this group.")
        }
    }

    @ViewBuilder private var choices: some View {
        let options = saved ? group.ids.compactMap { id in rows.first { $0.id == id } }
                            : rows.filter { $0.state == "review" }
        if options.isEmpty && !saved {
            Text("No reviews in this project.").foregroundStyle(.secondary)
        } else {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(options) { row in
                    let selected = group.selected.contains(row.id)
                    Button {
                        if saved { open(row) } else { group.toggle(row.id) }
                    } label: {
                        HStack(spacing: 10) {
                            if !saved {
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: "\(row.repository) · \(row.title)")
                                    .font(.body.weight(.medium))
                                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                                Text(verbatim: row.branch)
                                    .font(.caption.monospaced())
                                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                                    .truncationMode(.middle)
                                    .foregroundStyle(.secondary)
                                if let result = group.status[row.id] {
                                    Text(result).font(.callout.weight(.medium))
                                } else if saved {
                                    Text(row.state.capitalized).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 0)
                            if saved { Image(systemName: "arrow.up.forward.square").foregroundStyle(.secondary) }
                        }
                        .multilineTextAlignment(.leading)
                        .padding(.vertical, 5)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("batch.task.\(row.id)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityHint(saved ? "Open task" : "Toggle review")
                    .disabled(group.needsRefresh || (!saved && !selected && group.selected.count >= 8))
                    Divider()
                }
            }
        }
    }

    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            HStack { buttons.fixedSize(horizontal: true, vertical: false) }
            VStack(alignment: .leading, spacing: 10) { buttons }
        }
        .buttonStyle(.bordered)
        #if os(iOS)
        .controlSize(.large)
        #endif
        .disabled(group.needsRefresh)
    }

    @ViewBuilder private var buttons: some View {
        if saved {
            Button("Refresh results", systemImage: "arrow.clockwise") {
                perform(refresh: false) { await group.refreshResults(in: rows) }
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("batch.results")
            .disabled(!group.visible(in: rows))
            runButton
            Button("Forget group", role: .destructive) { confirmForget = true }
                .accessibilityIdentifier("batch.forget")
        } else {
            runButton.buttonStyle(.borderedProminent)
        }
    }

    private var runButton: some View {
        Button(saved ? "Resume unchanged checks" : "Run selected checks (\(group.ids.count))",
               systemImage: "play.circle") {
            perform { await group.run(in: rows) }
        }
        .accessibilityIdentifier("batch.run")
        .disabled(group.ids.count < 2 || !group.visible(in: rows) || model.catalog.actions?.contains("rerun") != true)
    }

    private func perform(refresh: Bool = true, _ action: @escaping @MainActor () async -> Void) {
        guard !model.busy, !model.loading, operation == nil else { return }
        operation = Task { @MainActor in
            defer { operation = nil }
            await action()
            if refresh && !Task.isCancelled && !group.needsRefresh { await model.refresh() }
        }
    }
}
