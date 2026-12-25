import XCTest
@testable import GaiaCode

final class WorkbenchTests: XCTestCase {
    private let data = Data("""
        {"id":"example","title":"Review","repository":"Fixture","branch":"main","host":"QA",
         "model":"example","state":"review","version":1,"updatedAt":"2026-01-01T00:00:00Z",
         "review":{"revision":"one","diff":"+One\\r\\n+Two","truncated":false,"checks":[]}}
        """.utf8)

    func testNoteLocationUsesSourceLinesButStoresSeparateDiffOffsets() throws {
        let fixture = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: #"+One\r\n+Two"#,
                with: #"--- a/file.swift\n+++ b/file.swift\n@@ -20 +36 @@\n-before\n+after"#)
        let snapshot = try ReviewSnapshot(data: Data(fixture.utf8))
        let file = try XCTUnwrap(snapshot.patch.files.first)
        let rows = file.lines.map { ReviewLocation(file: file, row: $0) }
        XCTAssertEqual(rows.map(\.id), [2, 3, 4])
        XCTAssertEqual(rows.map(\.label), ["Diff line 3", "Removed line 20", "Line 36"])
        XCTAssertEqual(rows.last?.path, "file.swift")
    }

    func testSnapshotGuards() throws {
        XCTAssertEqual(try ReviewSnapshot(data: data).lines, ["+One", "+Two"])
        let oversized = Data(repeating: 0, count: ReviewSnapshot.sizeLimit + 1)
        XCTAssertThrowsError(try ReviewSnapshot(data: oversized)) {
            guard case ReviewSnapshot.LoadError.tooLarge = $0 else { return XCTFail("Expected size limit") }
        }
        let missingRevision = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "one", with: "")
        XCTAssertThrowsError(try ReviewSnapshot(data: Data(missingRevision.utf8)))
    }

    @MainActor
    func testFailedImportRetainsSelectionAndNotes() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: url, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: url) }
        let model = WorkbenchViewModel()
        try model.open(url)
        let id = try XCTUnwrap(model.selected)
        model.notes[id] = [0: "check"]
        XCTAssertThrowsError(try model.open(url.deletingLastPathComponent()))
        XCTAssertEqual(model.current?.id, id)
        XCTAssertEqual(model.notes[id]?[0], "check")
    }

    @MainActor
    func testSessionOrderAndExpiry() async throws {
        let initial = try ReviewSnapshot(data: data).item
        let latest = try ReviewSnapshot(data: Data(String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: #""version":1"#, with: #""version":2"#).utf8)).item
        let model = SessionBrowserViewModel()
        model.show(initial)
        model.update(latest)
        model.show(initial, first: true)
        model.filter = "fixture"
        XCTAssertEqual(model.visible.map(\.version), [2])
        model.expire()
        XCTAssertNil(model.selected)
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertEqual(model.filter, "")
        XCTAssertTrue(model.renewalRequired)
    }
}
