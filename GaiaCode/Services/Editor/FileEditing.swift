import Foundation
import GaiaSDK

/// A fresh access check precedes each save. The mutation still compares the
/// original snapshot and file revision on the server to close races.
protocol FileEditing: Sendable {
    func capabilities() async throws -> CodeCapabilities
    func detail(id: String) async throws -> CodeSession
    func file(id: String, path: String) async throws -> CodeFile
    func save(_ file: CodeFile, content: String, in session: CodeSession,
              capabilities: CodeCapabilities, requestId: UUID) async throws -> CodeSession
}

extension CodeWorkspaceClient: FileEditing {
    func capabilities() async throws -> CodeCapabilities { try await sessions.capabilities() }
    func detail(id: String) async throws -> CodeSession { try await sessions.detail(id: id) }
}
