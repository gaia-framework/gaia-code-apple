import GaiaSDK
import SwiftUI

struct LinkedTasksView: View {
    @State private var model: LinkedTasksViewModel
    @State private var destination: CodeSession?
    @State private var confirmForgetPair = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    private let open: (CodeSession) -> Void

    init(
        api: any LinkedTaskClient, catalog: CodeCapabilities, rows: [CodeSession],
        current: String?, open: @escaping (CodeSession) -> Void
    ) {
        _model = State(initialValue: LinkedTasksViewModel(api: api, catalog: catalog, rows: rows, current: current))
        self.open = open
    }

    var body: some View {
        NavigationStack {
            GeometryReader { area in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(model.group.available
                            ? "Run checks across a group, or compare two tasks and prepare a handoff."
                            : "Choose two tasks to compare checks or prepare a handoff. Each runs independently.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        if model.failed {
                            ContentUnavailableView(
                                "Projects unavailable", systemImage: "folder.badge.questionmark",
                                description: Text("Refresh to check your access."))
                        } else {
                            if let warning = model.warning {
                                Label(warning, systemImage: "exclamationmark.triangle").font(.callout)
                            }
                            if model.saved.count == 2 { recovery }
                            filters
                            if model.group.available {
                                LinkedCheckGroup(model: model) { row in
                                    open(row)
                                    dismiss()
                                }
                            }
                            let horizontal = area.size.width >= 700 && !typeSize.isAccessibilitySize
                            let layout =
                                horizontal
                                ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
                                : AnyLayout(VStackLayout(spacing: 16))
                            layout {
                                column(0)
                                column(1)
                            }
                            if model.paired {
                                Button("Rerun both checks", systemImage: "play.circle") {
                                    Task { await model.rerun(model.selection) }
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(
                                    model.busy || model.loading || model.warning != nil
                                        || !model.selection.allSatisfy { model.checks(for: $0) != nil })
                            }
                        }
                        if model.loading || (model.busy && !model.group.busy) {
                            ProgressView(model.busy ? "Waiting for confirmation…" : "Loading tasks…")
                        }
                    }
                    .padding()
                    .frame(maxWidth: 1100)
                    .frame(maxWidth: .infinity)
                }
            }
            .privacySensitive()
            .navigationTitle("Linked tasks")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.disabled(model.busy)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.refresh() } }
                        .help("Refresh linked tasks")
                        .disabled(model.busy || model.loading)
                }
            }
        }
        .interactiveDismissDisabled(model.busy)
        .task(id: model.selection) { await model.refresh() }
        .sheet(item: $destination) { item in
            if let peer = model.details.values.first(where: { $0.id != item.id }) {
                TaskHandoffView(model: model, destination: item, peer: peer)
            }
        }
        #if os(macOS)
            .frame(minWidth: 750, idealWidth: 880, minHeight: 520, idealHeight: 660)
        #endif
    }

    private var recovery: some View {
        VStack(alignment: .leading, spacing: 8) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                Button("Open last check pair") { Task { await model.openSavedPair() } }
                if !typeSize.isAccessibilitySize { Spacer() }
                Button("Forget pair", role: .destructive) { confirmForgetPair = true }
                    .accessibilityIdentifier("linked.forget")
                    .confirmationDialog(
                        "Forget this check pair?", isPresented: $confirmForgetPair, titleVisibility: .visible
                    ) {
                        Button("Forget pair", role: .destructive) { Task { await model.forgetPair() } }
                        Button("Cancel", role: .cancel) { confirmForgetPair = false }
                    } message: {
                        Text("Running checks continue. You won’t be able to resume this pair.")
                    }
            }.buttonStyle(.bordered)
            if !model.pending.isEmpty {
                Button("Resume pending checks (\(model.pending.count))", systemImage: "play.circle") {
                    Task { await model.resumePending() }
                }.buttonStyle(.bordered)
            }
        }
        .disabled(model.busy || model.loading)
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Code project").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            SelectionMenu(
                title: "Code project",
                value: model.projects.first { $0.id == model.project }?.name ?? String(localized: "All active tasks"),
                selection: Binding(get: { model.project }, set: model.filter)
            ) {
                Text("All active tasks").tag("")
                ForEach(model.projects) { project in Text(project.name).tag(project.id) }
            }
            .disabled(model.busy || model.loading)
            if !model.loading && model.choices.count < 2 {
                Text("Choose a project with two active tasks, or load older sessions in the sidebar.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func column(_ index: Int) -> some View {
        let id = model.selection[index]
        let other = model.selection[1 - index]
        return GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                Text("Task \(index + 1)").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                let row = model.choices.first { $0.id == id } ?? model.details[id]
                SelectionMenu(
                    title: "Task \(index + 1)",
                    value: row.map { "\($0.repository) · \($0.title) · \($0.branch)" }
                        ?? (id.isEmpty ? String(localized: "Choose a task") : String(localized: "Saved task")),
                    selection: Binding(get: { id }, set: { model.choose($0, at: index) })
                ) {
                    Text("Choose a task").tag("")
                    if !id.isEmpty && !model.choices.contains(where: { $0.id == id }) {
                        Text(model.details[id]?.title ?? "Saved task").tag(id)
                    }
                    ForEach(model.choices.filter { $0.id != other }) { row in
                        Text("\(row.repository) · \(row.title) · \(row.branch)").tag(row.id)
                    }
                }
                .accessibilityIdentifier("linked.selector.\(index)")
                .disabled(model.busy || model.loading)
                if let result = model.results[id] {
                    Label(result.message, systemImage: result.retry == nil ? "info.circle" : "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if let task = model.details[id] {
                    Divider()
                    LinkedTaskEvidence(task: task, canRunChecks: model.checks(for: id) != nil)
                    Divider()
                    controls(task)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func controls(_ task: CodeSession) -> some View {
        let id = task.id
        return VStack(alignment: .leading, spacing: 8) {
            if model.results[id]?.retry != nil {
                Button("Retry request", systemImage: "arrow.clockwise") { Task { await model.retry(id) } }
            } else {
                Button("Open task", systemImage: "arrow.up.forward.square") {
                    open(task)
                    dismiss()
                }
                Button(task.review?.checkStatus == .noResults ? "Run checks" : "Rerun checks", systemImage: "play") {
                    Task { await model.rerun([id]) }
                }
                .disabled(model.checks(for: id) == nil)
                if model.canHandoff(to: id) {
                    Button("Prepare handoff here", systemImage: "arrow.down.left") { destination = task }
                        .accessibilityIdentifier("linked.handoff.\(id)")
                }
            }
        }
        .buttonStyle(.bordered)
        .disabled(model.busy || model.loading)
    }
}
