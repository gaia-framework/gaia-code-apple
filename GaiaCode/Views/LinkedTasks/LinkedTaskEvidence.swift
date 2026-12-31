import GaiaCodeReview
import GaiaSDK
import SwiftUI

struct LinkedTaskEvidence: View {
    let task: CodeSession
    let canRunChecks: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(task.repository).font(.headline)
            Label(task.branch, systemImage: "arrow.triangle.branch").font(.callout.monospaced())
            Text(task.title).font(.body.weight(.medium))
            CodeState(item: task)
            Text("\(task.host) · \(task.model)")
                .font(.caption).foregroundStyle(.secondary)
            if let url = task.githubPullRequestURL {
                CodePullRequestGroup(session: task)
                    .id([task.id, url.absoluteString])
            }
            if let message = task.message, !message.isEmpty { CodeMessage(message).font(.callout) }
            if let summary = task.history?.last?.summary, !summary.isEmpty, summary != task.message {
                DisclosureGroup("Last agent summary") { CodeMessage(summary).font(.callout) }
            }
            if let review = task.review {
                if let files = review.files, !files.isEmpty {
                    DisclosureGroup("Changed files (\(files.count))") {
                        ForEach(files.indices, id: \.self) { index in
                            Text(verbatim: "\(files[index].status) · \(files[index].path)")
                                .font(.caption.monospaced()).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                ReviewCheckResults(review, context: task.state == "review" ? .current(canRerun: canRunChecks) : .saved)
            }
        }
        .textSelection(.enabled)
    }
}
