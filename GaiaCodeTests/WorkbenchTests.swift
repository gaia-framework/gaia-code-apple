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

    @MainActor
    func testInspectorSelectionAndDiscussionAreScopedToSession() {
        let browser = SessionBrowserViewModel()
        browser.selected = "one"
        let panes = browser.panes
        panes.showInspector(canDiscuss: true)
        XCTAssertEqual(panes.tab, .side)
        XCTAssertTrue(panes.inspecting)
        panes.discussion.draft = "Check the date change"
        panes.select(.history)
        XCTAssertTrue(panes.inspecting)
        panes.select(.changes)
        XCTAssertFalse(panes.inspecting)
        browser.selected = "one"
        XCTAssertEqual(browser.panes.discussion.draft, "Check the date change")
        browser.selected = "two"
        XCTAssertTrue(browser.panes.discussion.draft.isEmpty)
        XCTAssertEqual(browser.panes.tab, .changes)
        browser.panes.showInspector(canDiscuss: false)
        XCTAssertEqual(browser.panes.tab, .history)
        browser.expire()
        XCTAssertFalse(browser.panes.inspecting)
    }

    @MainActor
    func testFileTabsRememberSourceAndAreClearedOnSessionChange() {
        let browser = SessionBrowserViewModel()
        browser.selected = "one"
        let files = browser.panes.files
        files.open("a/report.csv")
        files.showSource(true, for: "a/report.csv")
        files.open("b/report.csv")
        files.open("a/report.csv")
        XCTAssertEqual(files.paths, ["a/report.csv", "b/report.csv"])
        XCTAssertTrue(files.showsSource("a/report.csv"))
        XCTAssertFalse(files.showsSource("b/report.csv"))
        files.close("a/report.csv")
        XCTAssertEqual(files.selected, "b/report.csv")
        XCTAssertFalse(files.showsSource("a/report.csv"))
        files.close("b/report.csv")
        XCTAssertNil(files.selected)
        files.open("index.HTML")
        browser.selected = "two"
        XCTAssertTrue(browser.panes.files.paths.isEmpty)
        XCTAssertNil(browser.panes.files.selected)
    }

    @MainActor
    func testDiscussionOffersOnlySafeRelativeDocumentLinks() {
        let message = """
            [Page](./docs/Report%20one.MD#results) [Table](samples.tsv)
            [Other](https://example.test/remote.csv) [Same](samples.tsv)
            [Blocked](file:///etc/home.html) [Absolute](/secret.md) [Parent](../secret.md)
            [Escape](docs/%2e%2e/report.csv) [Config](.git/readme.md) [App](code.swift)
            """
        XCTAssertEqual(DiscussionExchange.fileReferences(in: message), ["docs/Report one.MD", "samples.tsv"])
        XCTAssertEqual(DocumentFormat("index.HTML"), .html)
        XCTAssertEqual(DocumentFormat("docs/README.mdown"), .markdown)
        XCTAssertEqual(DocumentFormat("docs/README.md.txt"), .source)
        XCTAssertEqual(DocumentFormat("spreadsheet.TSV"), .table("\t"))
    }

    func testInspectorResizesWithinReadableColumnWidths() {
        let compact = SessionColumns(width: 799, preferred: 455)
        XCTAssertFalse(compact.fits)
        XCTAssertEqual(compact.size(), 0)
        let tablet = SessionColumns(width: 900, preferred: 0)
        XCTAssertTrue(tablet.fits)
        XCTAssertEqual(tablet.size(), 441)
        XCTAssertEqual(tablet.size(offset: -500), 410)
        XCTAssertEqual(tablet.size(offset: 500), 520)
        let restored = SessionColumns(width: 900, preferred: 730)
        XCTAssertEqual(restored.size(offset: -10), 510)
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
        let before = model.refreshID
        model.show(latest)
        XCTAssertNotEqual(before, model.refreshID)
        let after = model.refreshID
        model.show(initial, first: true)
        XCTAssertEqual(after, model.refreshID)
        model.update(initial)
        model.filter = "fixture"
        XCTAssertEqual(model.visible.map(\.version), [2])
        model.expire()
        XCTAssertNil(model.selected)
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertEqual(model.filter, "")
        XCTAssertTrue(model.renewalRequired)
    }
}
