#if DEBUG
import Foundation
#if targetEnvironment(simulator) && os(iOS)
import UIKit
#endif

/// Isolated document fixture. Accepts only a single small synthetic image.
struct FixtureMedia {
    static let enabled = CommandLine.arguments.contains("--fixture-media")

    private var metadata: [String: Any]?
    private var data: String?
    private(set) var sent: [[String: Any]]?

    #if targetEnvironment(simulator) && os(iOS)
    @MainActor static func seedClipboard() {
        guard enabled else { return }
        let data = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 100)).pngData { context in
            UIColor.systemIndigo.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 160, height: 100))
            UIColor.white.setFill()
            for (index, height) in [25, 50, 45, 65].enumerated() {
                context.fill(CGRect(x: 24 + index * 30, y: 82 - height, width: 18, height: height))
            }
        }
        UIPasteboard.general.setItems([["public.png": data]],
                                       options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
    }
    #endif

    mutating func receive(_ body: [String: Any]) throws -> [String: Any] {
        guard Self.enabled, let size = body["size"] as? Int, (1...196_608).contains(size),
              body["offset"] as? Int == 0, body["mimeType"] as? String == "image/png",
              let encoded = body["data"] as? String, Data(base64Encoded: encoded)?.count == size,
              let id = body["id"] as? String, UUID(uuidString: id) != nil else {
            throw URLError(.badServerResponse)
        }
        let file = body.filter { !["offset", "data"].contains($0.key) }
        metadata = file
        data = encoded
        return ["offset": size, "attachment": file]
    }

    mutating func accept(_ body: [String: Any]) throws {
        guard Self.enabled else { return }
        guard let metadata, let id = metadata["id"] as? String,
              body["attachmentIds"] as? [String] == [id] else { throw URLError(.badServerResponse) }
        sent = [metadata]
    }

    func download(_ url: URL) throws -> Data {
        guard Self.enabled, let data, let metadata, let size = metadata["size"] as? Int,
              url.lastPathComponent == metadata["id"] as? String, url.query == "offset=0" else {
            throw URLError(.badServerResponse)
        }
        return try JSONSerialization.data(withJSONObject: ["offset": size, "data": data, "done": true])
    }
}
#endif
