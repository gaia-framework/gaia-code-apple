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
                Label("Isolated copy · No network", systemImage: "lock.shield")
                Text("Treat all output as untrusted. Review the image and command before running.")
                    .font(.callout).foregroundStyle(.secondary)
                Picker("Workspace extension", selection: $selected) {
                    Text("Choose an extension").tag("")
                    ForEach(options) { Text($0.name).tag($0.id) }
                }.pickerStyle(.menu).accessibilityIdentifier("guest.choose").disabled(busy || failed || result != nil)
                if let item = options.first(where: { $0.id == selected }) {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Image").font(.caption.weight(.medium))
                            Text(verbatim: item.image).font(.caption.monospaced())
                            Text("Command").font(.caption.weight(.medium))
                            Text(verbatim: item.command).font(.callout.monospaced())
                        }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                    }
                    if busy {
                        ProgressView("Running extension…")
                    } else if failed {
                        Label(
                            "No confirmation. Close and refresh the task before trying again.",
                            systemImage: "exclamationmark.triangle")
                    } else if let result {
                        Text("\(item.name) · \(revision.prefix(12)) · Exit \(result.exitCode)").font(.headline)
                        GuestEvidence(output: result.output)
                    } else {
                        Button("Run extension", systemImage: "play.fill") { Task { await execute(item) } }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.interactiveDismissDisabled(busy)
    }

    private func execute(_ item: CodeExtension) async {
        guard !busy && !failed && result == nil else { return }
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
            Text("\(report.viewport.capitalized) · \(report.width) px viewport · \(report.content) px content")
                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            Label(
                overflow > 0 ? "Web page exceeds the test viewport by \(overflow) px" : "Web page fits the test viewport",
                systemImage: overflow > 0 ? "exclamationmark.triangle" : "checkmark.circle")
            Text("Images without alt text · \(report.missingAlt)")
            if let capture {
                Image(decorative: capture, scale: 1).resizable().scaledToFit()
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
