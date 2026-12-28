import Foundation

extension ReviewSnapshot {
    static func read(_ url: URL) throws -> Self {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw LoadError.invalid
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try Self(data: handle.read(upToCount: sizeLimit + 1) ?? Data())
    }
}
