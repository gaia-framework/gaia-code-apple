import CryptoKit
import Foundation

actor EditorDraftStore {
    static let shared = EditorDraftStore()
    enum Failure: Error { case conflict, unavailable }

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
        let box = try AES.GCM.SealedBox(combined: data)
        let clear = try AES.GCM.open(box, using: key(false), authenticating: context)
        return try JSONDecoder().decode(EditorDraft.self, from: clear)
    }

    /// Serialize windows and reject overwriting a different window's edits.
    func replace(_ scope: EditorDraftScope, previous: UUID?, with next: EditorDraft?) throws {
        let (url, context) = try location(scope)
        guard try read(scope)?.id == previous else { throw Failure.conflict }
        guard let next else {
            if previous != nil { try FileManager.default.removeItem(at: url) }
            return
        }
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        let bytes = try JSONEncoder().encode(next)
        let sealed = try AES.GCM.seal(bytes, using: key(true), authenticating: context)
        guard let encrypted = sealed.combined else { throw Failure.unavailable }
        #if os(iOS)
        try encrypted.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try encrypted.write(to: url, options: .atomic)
        #endif
    }
}
