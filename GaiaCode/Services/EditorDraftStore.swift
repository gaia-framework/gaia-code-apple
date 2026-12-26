import CryptoKit
import Foundation
import Security

/// Safe to surface without including an underlying error, path or account.
enum DraftRecoveryIssue: Error, Equatable {
    case noScope, locked, missingEntitlement, missingKey, missingDraft, corrupt, conflict, unavailable

    init(_ error: Error) {
        switch error {
        case let issue as Self: self = issue
        case DraftKey.Failure.keychain(errSecInteractionNotAllowed),
             DraftKey.Failure.keychain(errSecNotAvailable):
            self = .locked
        case DraftKey.Failure.keychain(errSecMissingEntitlement): self = .missingEntitlement
        case DraftKey.Failure.keychain(errSecItemNotFound): self = .missingKey
        case DraftKey.Failure.keychain(errSecDecode): self = .corrupt
        #if os(iOS)
        case CocoaError.fileReadNoPermission, CocoaError.fileWriteNoPermission: self = .locked
        #endif
        default: self = .unavailable
        }
    }

    var message: String {
        switch self {
        case .noScope: "Draft recovery is unavailable for this server."
        case .locked: "Unlock this device and return to GAIA Code to retry draft protection."
        case .missingEntitlement: "This build lacks Keychain access. Retry with a correctly signed build."
        case .missingKey: "The original draft key is unavailable. The encrypted draft was left intact."
        case .missingDraft: "The saved draft is missing. Copy your edits before closing."
        case .corrupt: "The draft or its key couldn’t be verified. The original was left intact."
        case .conflict: "Another window changed this draft. Copy your edits before reopening the file."
        case .unavailable: "Draft storage is unavailable. Retry or copy your edits before closing."
        }
    }
}

actor EditorDraftStore {
    static let shared = EditorDraftStore()
    typealias Failure = DraftRecoveryIssue

    private let directory: URL
    private let key: @Sendable (Bool) throws -> SymmetricKey

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "EditorDrafts"),
         key: @escaping @Sendable (Bool) throws -> SymmetricKey = { try DraftKey.load(create: $0) }) {
        self.directory = directory
        self.key = key
    }

    private func location(_ scope: EditorDraftScope) throws -> (URL, Data) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let context = try encoder.encode(scope)
        let name = SHA256.hash(data: context).map { String(format: "%02x", $0) }.joined()
        return (directory.appending(path: name), context)
    }

    func read(_ scope: EditorDraftScope) throws -> EditorDraft? {
        let (url, context) = try location(scope)
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch CocoaError.fileReadNoSuchFile { return nil }
        let secret = try key(false)
        do {
            let box = try AES.GCM.SealedBox(combined: data)
            let clear = try AES.GCM.open(box, using: secret, authenticating: context)
            let draft = try JSONDecoder().decode(EditorDraft.self, from: clear)
            guard !draft.review.isEmpty, !draft.revision.isEmpty else { throw Failure.corrupt }
            return draft
        } catch { throw Failure.corrupt }
    }

    /// A missing item is a first install only when no protected records exist.
    /// In particular, opening B must not replace the key needed to recover A.
    private func writingKey() throws -> SymmetricKey {
        do { return try key(false) }
        catch DraftKey.Failure.keychain(errSecItemNotFound) {
            let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            guard !names.contains(where: { $0.count == 64 && $0.allSatisfy(\.isHexDigit) }) else {
                throw DraftKey.Failure.keychain(errSecItemNotFound)
            }
            try Task.checkCancellation()
            return try key(true)
        }
    }

    /// Compare, write and delete without yielding the store actor between operations.
    @discardableResult
    func replace(_ scope: EditorDraftScope, previous: UUID?, with next: EditorDraft?,
                 keepMatching: Bool = false) throws -> UUID? {
        try Task.checkCancellation()
        let (url, context) = try location(scope)
        let current = try read(scope)
        guard current?.id == previous else {
            throw current == nil ? Failure.missingDraft : Failure.conflict
        }
        try Task.checkCancellation()
        guard let next else {
            if previous != nil { try FileManager.default.removeItem(at: url) }
            return nil
        }
        if keepMatching, let current, current.review == next.review, current.revision == next.revision,
           current.text.utf8.elementsEqual(next.text.utf8) {
            return current.id
        }
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        let bytes = try JSONEncoder().encode(next)
        let sealed = try AES.GCM.seal(bytes, using: writingKey(), authenticating: context)
        guard let encrypted = sealed.combined else { throw Failure.unavailable }
        try Task.checkCancellation()
        #if os(iOS)
        try encrypted.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try encrypted.write(to: url, options: .atomic)
        #endif
        return next.id
    }
}
