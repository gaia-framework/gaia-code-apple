import Foundation
import Observation

@MainActor @Observable
final class WorkbenchViewModel {
    var snapshots: [ReviewSnapshot] = []
    var selected: UUID?
    var notes: [UUID: [Int: String]] = [:]

    var current: ReviewSnapshot? { snapshots.first { $0.id == selected } }

    private(set) var opening = false

    func open(_ url: URL) async throws {
        guard !opening else { return }
        opening = true
        defer { opening = false }
        // File providers and patch parsing can both take time. Keep the
        // security-scoped access and the read together off the UI thread.
        let snapshot = try await Task.detached(priority: .userInitiated) {
            try ReviewSnapshot.read(url)
        }.value
        try Task.checkCancellation()
        snapshots.insert(snapshot, at: 0)
        selected = snapshot.id
    }
}
