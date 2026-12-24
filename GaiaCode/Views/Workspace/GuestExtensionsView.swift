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
    @State private var capture: CGImage?

    var body: some View {
        if let report = CodeBrowserReport.parse(output) {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: report.title).font(.headline)
                Text("\(report.viewport.capitalized) · \(report.width) px viewport · \(report.content) px content")
                Label(
                    report.content > report.width ? "Content exceeds viewport" : "Content fits viewport",
                    systemImage: report.content > report.width ? "exclamationmark.triangle" : "checkmark.circle")
                Text("Images without alt text · \(report.missingAlt)")
                if let capture {
                    Image(decorative: capture, scale: 1).resizable().scaledToFit()
                        .accessibilityElement().accessibilityLabel("Isolated guest capture")
                }
            }.task(id: output) {
                capture = nil
                guard let data = report.capture, let source = CGImageSourceCreateWithData(data as CFData, nil),
                    CGImageSourceGetType(source) as String? == "public.jpeg"
                else { return }
                let options =
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceThumbnailMaxPixelSize: 1600,
                    ] as CFDictionary
                capture = CGImageSourceCreateThumbnailAtIndex(source, 0, options)
            }
        } else {
            Text(verbatim: output).font(.callout.monospaced()).textSelection(.enabled)
        }
    }
}
