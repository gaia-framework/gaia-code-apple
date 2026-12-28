import GaiaSDK
import SwiftUI

/// Saved task captures are read-only. They never open or reconnect a live browser.
struct BrowserEvidence: View {
    let captures: [CodeDebugEvidence]
    @State private var expanded = false

    var body: some View {
        // One before, one after and one workspace preview per turn.
        let visible = captures.prefix(3)
        DisclosureGroup(isExpanded: $expanded) {
            if expanded {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(visible.indices, id: \.self) { index in
                        BrowserCapture(evidence: visible[index])
                            .id(visible[index].jpeg)
                    }
                }
                .padding(.vertical, 8)
            }
        } label: {
            Label("Browser captures (\(visible.count))", systemImage: "photo.stack")
                .font(.subheadline.weight(.medium))
                .accessibilityIdentifier("history.browserCaptures")
        }
    }
}

private struct BrowserCapture: View {
    let evidence: CodeDebugEvidence
    @State private var image: CGImage?
    @State private var unavailable = false

    private var title: String {
        switch evidence.label {
        case "before": return "Before"
        case "after": return "After"
        default: return String(evidence.label.prefix(64))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title).font(.callout.weight(.medium))
            Text("Revision \(evidence.revision.prefix(12))")
                .font(.caption.monospaced()).foregroundStyle(.secondary)
            if let image {
                Image(image, scale: 1, label: Text("Browser capture · \(title)"))
                    .resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityIdentifier("history.browserCapture.image")
            } else if unavailable {
                Label("Capture unavailable", systemImage: "photo")
                    .foregroundStyle(.secondary)
            } else {
                ProgressView("Preparing capture…")
            }
        }
        .task {
            let frame = await BrowserFrame.decode(evidence)
            guard !Task.isCancelled else { return }
            image = frame
            unavailable = frame == nil
        }
    }
}
