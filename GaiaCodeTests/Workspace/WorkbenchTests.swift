import CryptoKit
import GaiaSDK
import SwiftUI
import XCTest
@testable import GaiaCode

final class WorkbenchTests: XCTestCase {
    /// Workbench tests exercise persistence and deletion without touching a user's
    /// drafts. Signed Keychain integration is covered by EditorDraftStoreTests.
    private func isolatedDraftStore() -> EditorDraftStore {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let key = SymmetricKey(size: .bits256)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return EditorDraftStore(directory: directory, key: { _ in key })
    }

    @MainActor
    func testRenewalRequiresRecentUseOrSelectedActiveTask() throws {
        let model = SessionBrowserViewModel()
        let now = Date()
        model.recordInteraction(now: now)
        XCTAssertTrue(model.recentlyUsed(now: now.addingTimeInterval(299)))
        let idle = now.addingTimeInterval(301)
        XCTAssertFalse(model.recentlyUsed(now: idle))
        let running = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: #""state":"review""#, with: #""state":"running""#)
        let task = try JSONDecoder().decode(CodeSession.self, from: Data(running.utf8))
        model.items = [task]
        XCTAssertFalse(model.recentlyUsed(now: idle))
        model.selected = task.id
        XCTAssertTrue(model.recentlyUsed(now: idle))
        model.expire()
        XCTAssertFalse(model.recentlyUsed(now: idle))
    }

    @MainActor
    func testPairingValidatesBeforeAnyExchange() async {
        var calls: [URL] = []
        let server = FixtureServer()
        let insecure = FixtureServer(scheme: "http")
        for address in ["invalid", insecure.endpoint, "\(server.origin)/code"] {
            let submitted = await PairingForm.submit(address: address) { calls.append($0) }
            XCTAssertFalse(submitted)
        }
        XCTAssertTrue(calls.isEmpty)
        let valid = await PairingForm.submit(address: " \(server.endpoint) ") { calls.append($0) }
        XCTAssertTrue(valid)
        XCTAssertEqual(calls.map { $0.absoluteString }, [server.endpoint])
    }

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
        XCTAssertEqual(panes.tab, .history)
        panes.showInspector(canDiscuss: true)
        XCTAssertEqual(panes.tab, .history)
        panes.select(.side)
        panes.select(.changes)
        panes.showInspector(canDiscuss: true)
        XCTAssertEqual(panes.tab, .side)
        XCTAssertTrue(panes.inspecting)
        panes.discussion.draft = "Check the date change"
        panes.coding.draft = "Verify the result"
        panes.select(.history)
        XCTAssertTrue(panes.inspecting)
        panes.select(.changes)
        XCTAssertFalse(panes.inspecting)
        browser.selected = "one"
        XCTAssertEqual(browser.panes.discussion.draft, "Check the date change")
        XCTAssertEqual(browser.panes.coding.draft, "Verify the result")
        browser.selected = "two"
        XCTAssertTrue(browser.panes.discussion.draft.isEmpty)
        XCTAssertTrue(browser.panes.coding.draft.isEmpty)
        XCTAssertEqual(browser.panes.tab, .history)
        browser.panes.showInspector(canDiscuss: false)
        XCTAssertEqual(browser.panes.tab, .history)
        browser.expire()
        XCTAssertFalse(browser.panes.inspecting)
    }

    @MainActor
    func testRunningSelectionOpensActivityWithoutSwitchingOnUpdates() throws {
        let browser = SessionBrowserViewModel()
        let running = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: #""state":"review""#, with: #""state":"running""#)
        let session = try JSONDecoder().decode(CodeSession.self, from: Data(running.utf8))
        browser.items = [session]
        browser.selected = session.id
        XCTAssertEqual(browser.panes.tab, .history)
        browser.panes.select(.changes)
        browser.selected = session.id
        XCTAssertEqual(browser.panes.tab, .changes)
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
    func testManyOpenTabsKeepTheirOrderAndPerFileModeIndependentOfRecency() {
        let files = SessionFiles()
        let paths = (0..<128).map { "Package\($0)/Docs/README.md" }
        for (index, path) in paths.enumerated() {
            files.open(path)
            files.showSource(index.isMultiple(of: 2), for: path)
        }
        XCTAssertEqual(files.paths, paths)
        XCTAssertEqual(files.recent.map(\.value), Array(paths.reversed()))

        files.open(paths[0])
        files.open(paths[64])
        files.open(paths[0])
        files.open(nil) // The fixed Changes tab is not a recent file.
        XCTAssertNil(files.active)
        XCTAssertEqual(files.paths, paths)
        XCTAssertEqual(files.recent.count, 128)
        XCTAssertEqual(Set(files.recent), Set(files.tabs))
        XCTAssertEqual(files.recent.prefix(3).map(\.value), [paths[0], paths[64], paths[127]])
        for (index, path) in paths.enumerated() {
            XCTAssertEqual(files.showsSource(path), index.isMultiple(of: 2))
        }

        files.close(paths[64])
        XCTAssertFalse(files.showsSource(paths[64]))
        XCTAssertFalse(files.recent.contains(FilePath(paths[64])))
        files.open(paths[64])
        XCTAssertEqual(files.tabs.last, FilePath(paths[64]))
        XCTAssertEqual(files.recent.first, FilePath(paths[64]))
        XCTAssertFalse(files.showsSource(paths[64]))
    }

    @MainActor
    func testTabsDistinguishCaseAndCanonicalUnicodeEquivalents() {
        let composed = "docs/caf\u{e9}.md"
        let decomposed = "docs/cafe\u{301}.md"
        let capitalized = "Docs/caf\u{e9}.md"
        XCTAssertEqual(composed, decomposed) // String equality would conflate these paths.
        let files = SessionFiles()
        let paths = [composed, decomposed, capitalized]
        for path in paths { files.open(path) }
        XCTAssertEqual(files.tabs.map(\.id), paths.map { Data($0.utf8) })
        XCTAssertEqual(Set(files.tabs).count, 3)
        files.showSource(true, for: decomposed)
        XCTAssertFalse(files.showsSource(composed))
        XCTAssertFalse(files.showsSource(capitalized))
        files.open(composed)
        files.close(decomposed)
        XCTAssertEqual(files.active, FilePath(composed))
        XCTAssertEqual(files.recent, [FilePath(composed), FilePath(capitalized)])
        XCTAssertFalse(files.showsSource(decomposed))
        XCTAssertEqual(files.tabs, [FilePath(composed), FilePath(capitalized)])
    }

    @MainActor
    func testDuplicateBasenamesShowOnlyNecessaryParentFolders() {
        let files = SessionFiles()
        let a = FilePath("packages/calendar/docs/notes.md")
        let b = FilePath("packages/meetings/docs/notes.md")
        let c = FilePath("drafts/notes.md")
        files.open(a.value)
        XCTAssertEqual(files.title(a), "notes.md")
        files.open(b.value)
        files.open(c.value)
        XCTAssertEqual(files.title(a), "calendar/docs/notes.md")
        XCTAssertEqual(files.title(b), "meetings/docs/notes.md")
        XCTAssertEqual(files.title(c), "drafts/notes.md")
        files.close(b.value)
        XCTAssertEqual(files.title(a), "docs/notes.md")
        files.close(c.value)
        XCTAssertEqual(files.title(a), "notes.md")
    }

    @MainActor
    func testExpiryHidesPathsAndRejectsCallbacksOnOldTabCollection() {
        let browser = SessionBrowserViewModel()
        browser.selected = "one"
        let files = browser.panes.files
        files.open("docs/notes.md")
        files.showSource(true, for: "docs/notes.md")
        browser.expire()
        files.open("stale.md")
        XCTAssertTrue(files.writes.invalidated)
        XCTAssertTrue(files.tabs.isEmpty)
        XCTAssertTrue(files.recent.isEmpty)
        XCTAssertNil(files.active)
        XCTAssertFalse(files.showsSource("docs/notes.md"))
        XCTAssertFalse(browser.panes.files === files)
        XCTAssertTrue(browser.panes.files.tabs.isEmpty)
    }

    @MainActor
    func testNativeEditorRemountRejectsLateDismantleAndExpiredAttachment() throws {
        let state = SourceEditorState()
        let original = SourceEditorMount(state)
        let buffer = try XCTUnwrap(original.attach {
            #if os(macOS)
            SourceEditorBuffer()
            #else
            SourceEditorBuffer(usingTextLayoutManager: false)
            #endif
        })
        original.binding = .constant("first mount")
        state.deactivate()
        XCTAssertNil(original.binding)
        XCTAssertNil(original.buffer)

        let replacement = SourceEditorMount(state)
        let attached = replacement.attach {
            XCTFail("Switching tabs must preserve the native editor and its undo history")
            return buffer
        }
        XCTAssertTrue(attached === buffer)
        replacement.binding = .constant("active mount")
        original.detach() // SwiftUI can dismantle the preceding view after setting up its replacement.
        XCTAssertTrue(replacement.buffer === buffer)
        XCTAssertEqual(replacement.binding?.wrappedValue, "active mount")

        state.invalidate()
        XCTAssertNil(replacement.binding)
        XCTAssertNil(replacement.buffer)
        XCTAssertNil(SourceEditorMount(state).attach { buffer })
    }

    func testNativeCaretClampsToComposedCharacterBoundariesAfterPageEdits() {
        let source = "a🍎e\u{301}"
        XCTAssertEqual(NSRange(location: 2, length: 0).clamped(to: source), NSRange(location: 1, length: 0))
        XCTAssertEqual(NSRange(location: 4, length: 40).clamped(to: source), NSRange(location: 3, length: 2))
        XCTAssertEqual(NSRange(location: 80, length: 8).clamped(to: source), NSRange(location: 5, length: 0))
        XCTAssertEqual(NSRange(location: NSNotFound, length: 0).clamped(to: ""), NSRange(location: 0, length: 0))
    }

    #if DEBUG
    @MainActor
    func testKeepSuspendedEditForNextTurnReopensOnlyAfterAuthorizedRead() async throws {
        let workspace = try DocumentsPreview.fixtureWorkspace()
        let catalog = try await workspace.sessions.capabilities()
        let session = try await workspace.sessions.detail(id: "calendar")
        let files = SessionFiles(draftStore: isolatedDraftStore())
        defer { files.invalidate() }
        let path = FilePath("Example.swift")
        files.open(path.value)
        await files.load(path, workspace: workspace, catalog: catalog, session: session, refreshID: UUID())
        let document = try XCTUnwrap(files.current)
        let draft = document.model.text + "\n// retained change"
        document.model.text = draft
        files.suspend()
        XCTAssertNil(files.current)
        XCTAssertTrue(files.pendingEdit === document)
        XCTAssertTrue(files.hasWork)
        let kept = await files.keepOnDevice(document)
        XCTAssertTrue(kept)
        XCTAssertFalse(files.hasWork)
        XCTAssertNil(files.pendingEdit)
        XCTAssertNil(files.writes.receipt)
        files.open(path.value)
        XCTAssertNil(files.current)
        await files.load(path, workspace: workspace, catalog: catalog, session: session, refreshID: UUID())
        let reopened = try XCTUnwrap(files.current)
        XCTAssertFalse(reopened === document)
        XCTAssertEqual(reopened.model.text, draft)
        XCTAssertTrue(reopened.model.dirty)
        await reopened.draft.remove()
    }

    @MainActor
    func testKeepRequiresReviewWhenAnotherWindowChangedTheDraft() async throws {
        let workspace = try DocumentsPreview.fixtureWorkspace()
        let catalog = try await workspace.sessions.capabilities()
        let session = try await workspace.sessions.detail(id: "calendar")
        let store = isolatedDraftStore()
        let files = SessionFiles(draftStore: store)
        defer { files.invalidate() }
        let path = FilePath("Example.swift")
        files.open(path.value)
        await files.load(path, workspace: workspace, catalog: catalog, session: session, refreshID: UUID())
        let document = try XCTUnwrap(files.current)
        let scope = try XCTUnwrap(document.draft.scope)
        let other = EditorDraft(id: UUID(), review: "other", revision: "external", text: "other edits")
        try await store.replace(scope, previous: nil, with: other)
        document.model.text = "my edits"
        XCTAssertTrue(document.canKeepOnDevice)
        let kept = await files.keepOnDevice(document)
        XCTAssertFalse(kept)
        XCTAssertFalse(document.canKeepOnDevice)
        XCTAssertFalse(document.draft.canRetry)
        XCTAssertTrue(files.pendingEdit === document)
        XCTAssertEqual(document.model.text, "my edits")
        let diskDraft = try await store.read(scope)
        XCTAssertEqual(diskDraft?.id, other.id)
    }

    @MainActor
    func testDisconnectFlushesPendingDeletionWhenTextWasReverted() async throws {
        let workspace = try DocumentsPreview.fixtureWorkspace()
        let catalog = try await workspace.sessions.capabilities()
        let session = try await workspace.sessions.detail(id: "calendar")
        let store = isolatedDraftStore()
        let files = SessionFiles(draftStore: store)
        defer { files.invalidate() }
        let path = FilePath("Example.swift")
        files.open(path.value)
        await files.load(path, workspace: workspace, catalog: catalog, session: session, refreshID: UUID())
        let document = try XCTUnwrap(files.current)
        let scope = try XCTUnwrap(document.draft.scope)
        document.model.text += "\n// temporary"
        let persisted = await document.draft.flush(document.model)
        XCTAssertTrue(persisted)
        document.model.text = document.model.file.content
        document.draft.checkpoint(document.model)
        XCTAssertFalse(document.model.dirty)
        XCTAssertTrue(document.draft.pendingWrite)
        files.suspend()
        let ready = await files.flushBeforeDisconnect()
        XCTAssertTrue(ready)
        XCTAssertFalse(document.draft.pendingWrite)
        XCTAssertFalse(files.hasWork)
        XCTAssertNil(files.pendingEdit)
        let restored = try await store.read(scope)
        XCTAssertNil(restored)
    }

    @MainActor
    func testLateEditorCallbacksCannotWriteAfterSwitchingAwayAndBack() async throws {
        let workspace = try DocumentsPreview.fixtureWorkspace()
        let catalog = try await workspace.sessions.capabilities()
        let session = try await workspace.sessions.detail(id: "calendar")
        let files = SessionFiles()
        defer { files.invalidate() }
        let a = FilePath("README.md")
        let b = FilePath("index.html")
        files.open(a.value)
        await files.load(a, workspace: workspace, catalog: catalog, session: session, refreshID: UUID())
        let first = try XCTUnwrap(files.current)
        first.editing = true
        let original = Data(first.model.text.utf8)
        let generation = first.generation
        let input = FileEditorInput(model: first.model, draft: first.draft, finishing: .constant(false)) {
            files.current === first && first.generation == generation && first.editing && !first.invalidated
        }
        XCTAssertTrue(input.editable)
        let stale = input.text

        files.open(b.value)
        await files.load(b, workspace: workspace, catalog: catalog, session: session, refreshID: UUID())
        let second = try XCTUnwrap(files.current)
        XCTAssertFalse(first === second)
        XCTAssertNotEqual(first.generation, generation)
        let other = Data(second.model.text.utf8)
        stale.wrappedValue = "late input on another tab"
        XCTAssertEqual(Data(second.model.text.utf8), other)
        files.open(a.value)
        XCTAssertTrue(files.current === first)
        XCTAssertTrue(first.editing)
        XCTAssertFalse(input.editable)
        stale.wrappedValue = "late input on a new mount of the original tab"
        XCTAssertEqual(Data(first.model.text.utf8), original)
        XCTAssertFalse(first.model.dirty)
        XCTAssertNil(files.writes.receipt)
    }
    #endif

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

    func testOfflineSearchKeepsOriginalLineOffsetsAndFileOrder() throws {
        let fixture = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: #"+One\r\n+Two"#,
                with: #"diff --git a/a.swift b/a.swift\n--- a/a.swift\n+++ b/a.swift\n@@ -1 +1 @@\n-before\n+after\ndiff --git a/b.swift b/b.swift\n--- a/b.swift\n+++ b/b.swift\n@@ -1 +1 @@\n-original\n+After"#)
        let snapshot = try ReviewSnapshot(data: Data(fixture.utf8))
        let result = try ReviewMatches(in: snapshot.patch, query: "after")
        XCTAssertEqual(result.files.map(\.path), ["a.swift", "b.swift"])
        let rows = result.files.flatMap { result.lines[$0.id] ?? [] }
        XCTAssertEqual(rows.map(\.id), [5, 11])
        XCTAssertEqual(rows.map { snapshot.lines[$0.id] }, ["+after", "+After"])
        XCTAssertTrue(try ReviewMatches(in: snapshot.patch, query: "missing").files.isEmpty)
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
        try await model.open(url)
        XCTAssertFalse(model.opening)
        let id = try XCTUnwrap(model.selected)
        model.notes[id] = [0: "check"]
        do {
            try await model.open(url.deletingLastPathComponent())
            XCTFail("A directory is not a review")
        } catch ReviewSnapshot.LoadError.invalid {
            XCTAssertFalse(model.opening)
        }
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
