import GaiaSDK
import SwiftUI

struct LinkedTaskEvidence: View {
    let task: CodeSession

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(task.repository).font(.headline)
            Label(task.branch, systemImage: "arrow.triangle.branch").font(.subheadline)
            Text(task.title).font(.body.weight(.medium))
            Text("\(task.host) · \(task.model) · \(task.state.capitalized)")
                .font(.caption).foregroundStyle(.secondary)
            if let message = task.message, !message.isEmpty { Text(message).font(.callout) }
            if let summary = task.history?.last?.summary, !summary.isEmpty, summary != task.message {
                DisclosureGroup("Last agent summary") { Text(verbatim: summary).font(.callout) }
            }
            if let review = task.review {
                Label("Saved review · \(review.revision.prefix(10))", systemImage: "doc.text")
                    .font(.caption.monospaced())
                if review.truncated {
                    Label("Incomplete diff", systemImage: "exclamationmark.triangle").font(.caption)
                }
                if let files = review.files, !files.isEmpty {
                    DisclosureGroup("Changed files (\(files.count))") {
                        ForEach(files.indices, id: \.self) { index in
                            Text(verbatim: "\(files[index].status) · \(files[index].path)")
                                .font(.caption.monospaced()).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                if review.checks.isEmpty { Text("No saved checks").foregroundStyle(.secondary) }
                ForEach(review.checks.indices, id: \.self) { index in
                    let check = review.checks[index]
                    DisclosureGroup {
                        let output = check.output ?? ""
                        let tail = String(output.suffix(8_000))
                        Text(verbatim: output.isEmpty ? "No output recorded." : (tail == output ? tail : "…" + tail))
                            .font(.caption.monospaced()).frame(maxWidth: .infinity, alignment: .leading)
                    } label: {
                        Label("\(check.name) · \(check.status.capitalized)", systemImage:
                            check.status == "passed" ? "checkmark.circle" : check.status == "failed" ? "xmark.circle" : "clock")
                    }
                }
            }
        }
        .textSelection(.enabled)
    }
}
