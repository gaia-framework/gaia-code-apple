import SwiftUI
import UniformTypeIdentifiers

/// Offline reviews stay separate from the paired account and are never uploaded.
struct Workbench: View {
    var openingOffline: () -> Void = { /* The offline-only workbench has no pairing to suspend. */ }
    let onPair: () -> Void
    @State private var model = WorkbenchViewModel()
    @State private var importing = false
    @State private var invalid = false

    var body: some View {
        Group {
            if model.snapshots.isEmpty {
                WelcomeView(onPair: onPair, openReview: { openingOffline(); importing = true })
            } else {
                reviews
            }
        }
        .disabled(model.opening)
        .overlay {
            if model.opening {
                ProgressView("Opening review…").padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            Task {
                do {
                    try await model.open(result.get())
                } catch CocoaError.userCancelled {
                    return
                } catch { invalid = true }
            }
        }
        .alert("Couldn’t open this review", isPresented: $invalid) {
            Button("OK") { invalid = false }
        } message: {
            Text("Choose a session JSON file with changes and a revision, up to 1 MiB.")
        }

    }

    private var reviews: some View {
        NavigationSplitView {
            List(selection: $model.selected) {
                Section("Reviews") {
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
            .navigationTitle("Reviews")
            .toolbar {
                Button("Pair with GAIA", systemImage: "link", action: onPair)
                Button("Open review", systemImage: "folder") { importing = true }
                    .keyboardShortcut("o")
            }
        } detail: {
            if let current = model.current {
                ReviewPane(
                    snapshot: current,
                    notes: Binding(
                        get: { model.notes[current.id] ?? [:] }, set: { model.notes[current.id] = $0 }
                    )
                ).id(current.id)
            } else {
                ContentUnavailableView(
                    "Select a review", systemImage: "doc.text.magnifyingglass",
                    description: Text("Inspect changes and checks, then share a line-specific review note."))
            }
        }
    }
}
