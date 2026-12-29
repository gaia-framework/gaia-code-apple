import GaiaSDK
import ImageIO
import SwiftUI

struct GuestExtensionsView: View {
    let options: [CodeExtension]
    let revision: String
    let run: (CodeExtension) async throws -> CodeCommandResult
    @State private var selected = ""
    @State private var busy = false
    @State private var failed = false
    @State private var result: CodeCommandResult?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Label("Isolated copy · No network", systemImage: "lock.shield").font(.headline)
                if result == nil {
                    Text("Review the image and command before running. Treat output as untrusted.")
                        .font(.callout).foregroundStyle(.secondary)
                    SelectionMenu(
                        title: "Workspace extension",
                        value: options.first { $0.id == selected }?.name ?? String(localized: "Choose an extension"),
                        selection: $selected
                    ) {
                        Text("Choose an extension").tag("")
                        ForEach(options) { Text($0.name).tag($0.id) }
                    }.accessibilityIdentifier("guest.choose").disabled(busy || failed)
                }
                if let item = options.first(where: { $0.id == selected }) {
                    if let result {
                        Label("\(item.name) · Exit \(result.exitCode)",
                              systemImage: result.exitCode == 0 ? "checkmark.circle" : "exclamationmark.triangle")
                            .font(.headline)
                        Text("Revision \(revision.prefix(12))").font(.caption.monospaced()).foregroundStyle(.secondary)
                        Text("Treat extension output as untrusted.").font(.caption).foregroundStyle(.secondary)
                        GuestEvidence(output: result.output)
                        Divider()
                        DisclosureGroup("Reviewed command") { recipe(item) }
                    } else {
                        recipe(item)
                    }
                    if busy {
                        ProgressView("Running extension…")
                    } else if failed {
                        Label(
                            "No confirmation. Close and refresh the task before trying again.",
                            systemImage: "exclamationmark.triangle")
                    } else if result == nil {
                        Button("Run extension", systemImage: "play.fill") { Task { await execute(item) } }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }.frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .id(result != nil)
        .interactiveDismissDisabled(busy)
    }

    private func recipe(_ item: CodeExtension) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Text("Container image").font(.caption.weight(.medium))
                Text(verbatim: item.image).font(.caption.monospaced())
                Text("Command").font(.caption.weight(.medium))
                Text(verbatim: item.command).font(.callout.monospaced())
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
    }

    private func execute(_ item: CodeExtension) async {
        guard item.id == selected, !busy && !failed && result == nil else { return }
        busy = true
        defer { busy = false }
        do { result = try await run(item) } catch { failed = true }
    }
}

struct GuestEvidence: View {
    let output: String

    @State private var result: (source: String, report: CodeBrowserReport?, image: CGImage?)?

    var body: some View {
        Group {
            if let result, result.source == output {
                if let report = result.report {
                    page(report, capture: result.image)
                } else {
                    Text(verbatim: output).font(.callout.monospaced()).textSelection(.enabled)
                }
            } else {
                ProgressView("Loading results…")
            }
        }
        .task(id: output) {
            let (report, capture) = await Task.detached(priority: .userInitiated) { [output] in
                let report = CodeBrowserReport.parse(output)
                return (report, report?.capture.flatMap(Self.thumbnail))
            }.value
            guard !Task.isCancelled else { return }
            result = (output, report, capture)
        }
    }

    private func page(_ report: CodeBrowserReport, capture: CGImage?) -> some View {
        let overflow = report.content - report.width
        return VStack(alignment: .leading, spacing: 8) {
            Label("Web page layout", systemImage: "safari").font(.subheadline.weight(.medium))
            Text(verbatim: report.title).font(.headline)
            if let requested = report.requestedWidth, requested != report.width {
                Text("\(report.viewport.capitalized) · \(report.content) px content")
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                Label("The page used a \(report.width) px viewport. Expected \(requested) px.",
                      systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
                if overflow > 0 {
                    Text("Content exceeds the measured viewport by \(overflow) px.")
                }
            } else {
                Text("\(report.viewport.capitalized) · \(report.width) px viewport · \(report.content) px content")
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                Label(
                    overflow > 0 ? "Web page exceeds the test viewport by \(overflow) px" : "Web page fits the test viewport",
                    systemImage: overflow > 0 ? "exclamationmark.triangle" : "checkmark.circle")
            }
            Text("Images without alt text · \(report.missingAlt)")
            if let capture {
                Image(decorative: capture, scale: 1).resizable().scaledToFit()
                    .frame(maxWidth: CGFloat(capture.width))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .frame(maxWidth: .infinity)
                    .accessibilityElement().accessibilityLabel("Isolated web page capture")
            }
        }
    }

    private nonisolated static func thumbnail(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == "public.jpeg" else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }
}
