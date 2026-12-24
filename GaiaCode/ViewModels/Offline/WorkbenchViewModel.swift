import Foundation
import Observation

@MainActor @Observable
final class WorkbenchViewModel {
    var snapshots: [ReviewSnapshot] = []
    var selected: UUID?
    var notes: [UUID: [Int: String]] = [:]

    var current: ReviewSnapshot? { snapshots.first { $0.id == selected } }

    func open(_ url: URL) throws {
        let snapshot = try ReviewSnapshot.read(url)
        snapshots.insert(snapshot, at: 0)
        selected = snapshot.id
    }
}
