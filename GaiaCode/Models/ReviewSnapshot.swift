import Foundation
import GaiaSDK

struct ReviewSnapshot: Identifiable {
    let item: CodeSession
    let review: CodeSession.Review
    let id = UUID()
    let lines: [String]
    let patch: CodePatch

    static let sizeLimit = 1_048_576

    enum LoadError: Error { case invalid, tooLarge }

    init(data: Data) throws {
        guard data.count <= Self.sizeLimit else { throw LoadError.tooLarge }
        let decoded = try JSONDecoder().decode(CodeSession.self, from: data)
        guard let review = decoded.review, !review.revision.isEmpty, !decoded.id.isEmpty, decoded.version > 0
        else { throw LoadError.invalid }
        item = decoded
        self.review = review
        lines = review.diff.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        patch = CodePatch(review)
    }
}
