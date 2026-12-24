import SwiftUI
import UniformTypeIdentifiers

/// Offline reviews stay separate from the paired account and are never uploaded.
struct Workbench: View {
    let onPair: () -> Void
    @State private var model = WorkbenchViewModel()
    @State private var importing = false
    @State private var invalid = false

    var body: some View {
        NavigationSplitView {
            List(selection: $model.selected) {
                Section(model.snapshots.isEmpty ? "" : "Reviews") {
                    ForEach(model.snapshots) { snapshot in
                        NavigationLink(value: snapshot.id) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(snapshot.item.title).font(.headline).lineLimit(2)
                                Text("\(snapshot.item.repository) · \(snapshot.item.branch)")
                                    .font(.subheadline).foregroundStyle(.secondary)
                                Text("Version \(snapshot.item.version)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 236, ideal: 282, max: 360)
            .navigationTitle("GAIA Code")
            .overlay {
                if model.snapshots.isEmpty {
                    ContentUnavailableView {
                        Label("Open a review", systemImage: "doc.badge.plus")
                    } description: {
                        Text("Choose a GAIA Code session JSON file for offline review. Nothing is uploaded.")
                    } actions: {
                        Button("Open file…") { importing = true }.buttonStyle(.borderedProminent)
                        Button("Pair with GAIA", action: onPair)
                    }
                }
            }
            .toolbar {
                Button("Pair with GAIA", systemImage: "link", action: onPair)
                Button("Open review", systemImage: "folder") { importing = true }
                    .keyboardShortcut("o")
            }
        } detail: {
            if let current = model.current {
                ReviewPane(snapshot: current, notes: Binding(
                    get: { model.notes[current.id] ?? [:] }, set: { model.notes[current.id] = $0 }
                )).id(current.id)
            } else {
                ContentUnavailableView("Select a review", systemImage: "doc.text.magnifyingglass",
                    description: Text("Inspect changes and checks, then share a line-specific review note."))
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                try model.open(result.get())
            } catch CocoaError.userCancelled {
                return
            } catch { invalid = true }
        }
        .alert("Couldn’t open this review", isPresented: $invalid) {
            Button("OK") {}
        } message: {
            Text("Choose a session JSON file with changes and a revision, up to 1 MiB.")
        }
    }
}
