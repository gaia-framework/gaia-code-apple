import GaiaSDK
import SwiftUI

/// A parent may start work in several repositories. Each row opens its own
/// authorized review. No write or approval is shared across those sessions.
struct RelatedRepositories: View {
    let parent: CodeSession
    let api: CodeSessionsClient
    let canNavigate: Bool
    let open: ((CodeSession) -> Void)?
    let changes: () -> Void
    let checks: (() -> Void)?
    private var tasks: [CodeSession.RelatedTask] { parent.relatedTasks ?? [] }

    @State private var presenting = false

    var body: some View {
        let group = open != nil && (!tasks.isEmpty || parent.parentTaskId != nil)
        let totals = RepositoryTotals(
            files: [parent.review?.files?.count] + (group ? tasks.map(\.changedFiles) : []),
            checks: [parent.review?.checks.map(\.status)] + (group ? tasks.map(\.checks) : [])
        )
        if group {
            groupSummary(totals)
                .sheet(isPresented: $presenting) {
                    RepositoryList(current: parent, api: api, canNavigate: canNavigate, open: open,
                                   changes: changes, presented: $presenting)
                }
        } else if (totals.files ?? 0) > 0 || totals.checks != .noResults {
            VStack(spacing: 0) {
                if let count = totals.files, count > 0 {
                    shortcut(fileCount(count), icon: "doc.on.doc", detail: "View diff", action: changes)
                    if totals.checks != .noResults { Divider() }
                }
                if totals.checks != .noResults {
                    shortcut(checkTitle(totals.checks), icon: "checkmark.seal",
                             detail: "View checks", action: checks ?? changes)
                }
            }
            .padding(.horizontal, 12)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private func fileCount(_ count: Int) -> String {
        count == 1 ? "1 changed file" : "\(count) changed files"
    }

    private func groupSummary(_ totals: RepositoryTotals) -> some View {
        let details = [totals.files.map(fileCount), totals.checks == .noResults ? nil : checkTitle(totals.checks)]
            .compactMap { $0 }.joined(separator: " · ")
        return Button {
            presenting = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "arrow.triangle.branch").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text(tasks.isEmpty ? "Repositories · \(parent.repository)" : "\(tasks.count + 1) repositories")
                        .fontWeight(.medium)
                    if !details.isEmpty {
                        Text(details).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.secondary)
            }
            .font(.callout)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(minHeight: 44)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("View changes, checks and pull requests by repository.")
        .accessibilityIdentifier("code.related.repositories")
    }

    private var hitSize: CGFloat {
        #if os(macOS)
            28
        #else
            44
        #endif
    }

    private func checkTitle(_ status: CodeSession.Review.CheckStatus) -> String {
        switch status {
        case .passed: "Workspace checks passed"
        case .failed: "Workspace checks failed"
        case .incomplete: "Workspace checks incomplete"
        case .noResults: "No workspace checks"
        }
    }

    private func shortcut(_ title: String, icon: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Label(title, systemImage: icon)
                Spacer(minLength: 0)
                if !detail.isEmpty {
                    ViewThatFits { Text(detail).fixedSize().foregroundStyle(.secondary); Color.clear.frame(width: 0) }
                }
                Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.secondary)
            }
            .font(.callout)
            .frame(minHeight: max(36, hitSize))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
