import CryptoKit
import LocalAuthentication
import Security
import XCTest
import os
@testable import GaiaCode

extension EditorDraftStoreTests {
    private struct Items: DraftKey.Items {
        struct State {
            var legacy: SymmetricKey?
            var protected: SymmetricKey?
            var authenticated: LAContext?
            var cancel = false
            var prompts = 0
            var legacyReads = 0
            var interactiveReads = 0
            var insertions = 0
        }

        let state = OSAllocatedUnfairLock(initialState: State())

        func read(_ account: DraftKey.Account, context: LAContext) throws -> SymmetricKey? {
            try state.withLock { value in
                if !context.interactionNotAllowed { value.interactiveReads += 1 }
                if account == .legacy {
                    value.legacyReads += 1
                    return value.legacy
                }
                guard let key = value.protected else { return nil }
                if value.authenticated !== context {
                    guard !context.interactionNotAllowed else {
                        throw DraftKey.Failure.keychain(errSecInteractionNotAllowed)
                    }
                    value.prompts += 1
                    guard !value.cancel else { throw DraftKey.Failure.keychain(errSecUserCanceled) }
                    value.authenticated = context
                }
                return key
            }
        }

        func insert(_ key: SymmetricKey, context _: LAContext) {
            state.withLock {
                $0.insertions += 1
                if $0.protected == nil { $0.protected = key }
            }
        }

        func removeLegacy() {
            state.withLock { $0.legacy = nil }
        }
    }

    @MainActor
    func testCanceledUpgradeResumesWithoutReplacingTheKeyOrTheDraft() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let f = try fixture()
        let original = SymmetricKey(size: .bits256)
        let oldStore = EditorDraftStore(directory: directory) { _ in original }
        let draft = EditorDraft(id: UUID(), review: "one", revision: "first", text: "recover this")
        try await oldStore.replace(f.scope, previous: nil, with: draft)
        let url = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        let bytes = try Data(contentsOf: url)
        let items = Items()
        items.state.withLock { $0.legacy = original; $0.cancel = true }
        let store = EditorDraftStore(directory: directory, items: items)
        let model = FileEditorViewModel(snapshot: f.session, file: f.file)
        let recovery = EditorDraftViewModel(scope: f.scope, store: store)
        await recovery.restore(into: model)
        XCTAssertEqual(recovery.issue, .authentication)
        XCTAssertEqual(model.text, f.file.content)
        XCTAssertEqual(items.state.withLock { $0.legacy }, original)
        XCTAssertEqual(items.state.withLock { $0.protected }, original)
        XCTAssertEqual(try Data(contentsOf: url), bytes)

        await recovery.retry(model)
        XCTAssertEqual(recovery.issue, .authentication)
        XCTAssertEqual(items.state.withLock { $0.legacyReads }, 1, "A denied protected read must never fall back to v1")
        items.state.withLock { $0.cancel = false }
        await recovery.retry(model)
        XCTAssertEqual(model.text, draft.text)
        XCTAssertTrue(recovery.saved)
        XCTAssertNil(items.state.withLock { $0.legacy })
        XCTAssertEqual(items.state.withLock { $0.insertions }, 1)
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }

    @MainActor
    func testRetryAfterCanceledEditProtectsTextTypedWhileLocked() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let f = try fixture()
        let items = Items()
        items.state.withLock { $0.cancel = true }
        let store = EditorDraftStore(directory: directory, items: items)
        let model = FileEditorViewModel(snapshot: f.session, file: f.file)
        let draft = EditorDraftViewModel(scope: f.scope, store: store)
        await draft.restore(into: model)
        await draft.prepareForEditing(model)
        XCTAssertEqual(draft.issue, .authentication)

        let edits = "Typed before retry"
        model.text = edits
        let savedWhileLocked = await draft.flush(model)
        XCTAssertFalse(savedWhileLocked)
        XCTAssertFalse(draft.saved)
        XCTAssertEqual(items.state.withLock { $0.prompts }, 1)

        XCTAssertTrue(draft.needsUnlock)
        items.state.withLock { $0.cancel = false }
        let kept = await draft.keepDraft(model)
        XCTAssertTrue(kept)
        XCTAssertFalse(draft.needsUnlock)
        XCTAssertEqual(model.text, edits)
        XCTAssertNil(draft.issue)
        XCTAssertTrue(draft.saved)
        let flushed = await draft.flush(model)
        XCTAssertTrue(flushed)
        let restored = try await store.read(f.scope)
        XCTAssertEqual(restored?.text, edits)
        XCTAssertEqual(items.state.withLock { $0.prompts }, 2)
    }

    #if DEBUG
    @MainActor
    func testKeepFromComposerUnlocksSuspendedEditsOnlyOnExplicitRetry() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let items = Items()
        items.state.withLock { $0.cancel = true }
        let store = EditorDraftStore(directory: directory, items: items)
        let workspace = try DocumentsPreview.fixtureWorkspace()
        let catalog = try await workspace.sessions.capabilities()
        let session = try await workspace.sessions.detail(id: "calendar")
        let files = SessionFiles(draftStore: store)
        defer { files.invalidate() }
        let path = FilePath("Example.swift")
        files.open(path.value)
        await files.load(path, workspace: workspace, catalog: catalog, session: session, refreshID: UUID())
        let document = try XCTUnwrap(files.current)
        let scope = try XCTUnwrap(document.draft.scope)
        await document.draft.prepareForEditing(document.model)
        XCTAssertTrue(document.draft.needsUnlock)
        document.model.text += " Retain suspended text"
        let expected = document.model.text
        files.suspend()
        XCTAssertTrue(document.draft.canRetry)
        XCTAssertTrue(document.canKeepOnDevice)
        document.cleanup = .discarded
        XCTAssertFalse(document.canKeepOnDevice)
        XCTAssertFalse(document.canSaveOnClose)
        document.cleanup = nil
        let denied = await files.keepOnDevice(document)
        XCTAssertFalse(denied)
        XCTAssertTrue(files.pendingEdit === document)
        items.state.withLock { $0.cancel = false }
        let kept = await files.keepOnDevice(document)
        XCTAssertTrue(kept)
        XCTAssertNil(files.pendingEdit)
        let stored = try await store.read(scope)
        XCTAssertEqual(stored?.text, expected)
        XCTAssertNil(files.writes.receipt)
    }
    #endif

    @MainActor
    func testCleanupAfterCanceledRestorePreservesUnseenDraft() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let f = try fixture()
        let items = Items()
        let original = EditorDraft(id: UUID(), review: "one", revision: "first", text: "Previous draft")
        let writer = EditorDraftStore(directory: directory, items: items)
        try await writer.prepareForEditing()
        try await writer.replace(f.scope, previous: nil, with: original)

        let reopened = EditorDraftStore(directory: directory, items: items)
        let model = FileEditorViewModel(snapshot: f.session, file: f.file)
        let draft = EditorDraftViewModel(scope: f.scope, store: reopened)
        items.state.withLock { $0.cancel = true }
        await draft.restore(into: model)
        XCTAssertEqual(draft.issue, .authentication)
        XCTAssertEqual(model.text, f.file.content)
        model.text = "New edits"

        items.state.withLock { $0.cancel = false }
        let removed = await draft.remove()
        XCTAssertFalse(removed)
        XCTAssertEqual(draft.issue, .locked)
        XCTAssertEqual(items.state.withLock { $0.prompts }, 2)
        let retried = await draft.remove(allowInteraction: true)
        XCTAssertFalse(retried)
        XCTAssertEqual(draft.issue, .conflict)
        XCTAssertTrue(draft.cleanupBlocked)
        XCTAssertEqual(items.state.withLock { $0.prompts }, 3)
        XCTAssertEqual(model.text, "New edits")
        let retained = try await reopened.read(f.scope)
        XCTAssertEqual(retained?.id, original.id)
        XCTAssertEqual(retained?.text, original.text)
    }

    func testDifferentKeysDoNotAllowDeletingEitherCopy() {
        let items = Items()
        let original = SymmetricKey(size: .bits256)
        let other = SymmetricKey(size: .bits256)
        items.state.withLock { $0.legacy = original; $0.protected = other }
        XCTAssertThrowsError(try DraftKey(items: items).load(create: true, allowInteraction: true)) {
            XCTAssertEqual(DraftRecoveryIssue($0), .corrupt)
        }
        XCTAssertEqual(items.state.withLock { $0.legacy }, original)
        XCTAssertEqual(items.state.withLock { $0.protected }, other)
        XCTAssertEqual(items.state.withLock { $0.insertions }, 0)
    }

    @MainActor
    func testEditAuthorizesOnceAndCheckpointsStaySilentUntilExplicitRetry() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let f = try fixture()
        let items = Items()
        let store = EditorDraftStore(directory: directory, items: items)
        let model = FileEditorViewModel(snapshot: f.session, file: f.file)
        let draft = EditorDraftViewModel(scope: f.scope, store: store)
        await draft.restore(into: model)
        XCTAssertEqual(items.state.withLock { $0.interactiveReads }, 0)
        await draft.prepareForEditing(model)
        XCTAssertEqual(items.state.withLock { $0.prompts }, 1)
        let beforeTyping = items.state.withLock { $0.interactiveReads }
        for text in ["first", "second"] {
            model.text = text
            let saved = await draft.flush(model)
            XCTAssertTrue(saved)
        }
        items.state.withLock { $0.authenticated = nil }
        model.text = "unsaved"
        let saved = await draft.flush(model)
        XCTAssertFalse(saved)
        XCTAssertEqual(draft.issue, .locked)
        XCTAssertEqual(items.state.withLock { $0.interactiveReads }, beforeTyping)
        XCTAssertEqual(items.state.withLock { $0.prompts }, 1)
        await draft.retry(model)
        XCTAssertTrue(draft.saved)
        XCTAssertEqual(items.state.withLock { $0.prompts }, 2)
        let restored = try await store.read(f.scope)
        XCTAssertEqual(restored?.text, "unsaved")
        items.state.withLock { $0.authenticated = nil }
        let removed = await draft.remove()
        XCTAssertFalse(removed)
        let retried = await draft.remove(allowInteraction: true)
        XCTAssertTrue(retried)
        XCTAssertEqual(items.state.withLock { $0.prompts }, 3)
    }
}
