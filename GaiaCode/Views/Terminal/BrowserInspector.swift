import GaiaSDK
import ImageIO
import SwiftUI

struct BrowserInspector: View {
    let lease: CodeShell
    let snapshot: CodeDebugger
    let send: (CodeDebugger.Action) -> Void
    @State private var image: CGImage?
    @State private var previous: CGImage?
    @State private var pinnedSize = CodeBrowserViewport.legacy
    @State private var x = ""
    @State private var y = ""
    @State private var invalid = false

    private var viewport: CodeBrowserViewport { snapshot.viewport ?? .legacy }
    private var point: BrowserPoint? { BrowserPoint(x: x, y: y, viewport: viewport) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Isolated browser").font(.headline)
                Spacer()
                Button("Capture", systemImage: "camera") { send(.capture) }
                    .disabled(!CodeDebugger.Action.capture.allowed(in: lease))
                    .accessibilityIdentifier("debug.capture")
            }
            if let page = snapshot.page, !page.isEmpty {
                Text(verbatim: page).font(.caption.monospaced()).foregroundStyle(.secondary)
                    .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            }
            if invalid {
                Text("Preview unavailable. Request another capture.").font(.callout)
            } else if let image {
                if let previous {
                    Text("Before").font(.caption).foregroundStyle(.secondary)
                    preview(previous, title: "Reference capture", size: pinnedSize)
                    Text("Current").font(.caption).foregroundStyle(.secondary)
                }
                preview(image, title: "Current browser capture", size: viewport)
                    .overlay {
                        GeometryReader { proxy in
                            ZStack(alignment: .topLeading) {
                                Color.clear.contentShape(Rectangle())
                                    .onTapGesture { location in
                                        if let selection = BrowserPoint(location: location, size: proxy.size, viewport: viewport) {
                                            x = String(selection.x)
                                            y = String(selection.y)
                                        }
                                    }
                                if let point {
                                    Image(systemName: "scope")
                                        .foregroundStyle(.white)
                                        .padding(3).background(Color.accentColor, in: Circle())
                                        .position(
                                            x: CGFloat(point.x) / CGFloat(viewport.width) * proxy.size.width,
                                            y: CGFloat(point.y) / CGFloat(viewport.height) * proxy.size.height
                                        ).allowsHitTesting(false)
                                }
                            }
                        }.clipped()
                    }
                Button(previous == nil ? "Pin for comparison" : "Remove reference") {
                    pinnedSize = viewport
                    previous = previous == nil ? image : nil
                }
                Text(
                    snapshot.state == .running
                        ? "Select a point in the image or enter coordinates, then click."
                        : "Continue the program before sending a click."
                ).font(.caption).foregroundStyle(.secondary)
                HStack {
                    TextField("X", text: $x).accessibilityLabel("X coordinate from 0 to \(viewport.width - 1)")
                    TextField("Y", text: $y).accessibilityLabel("Y coordinate from 0 to \(viewport.height - 1)")
                    Button("Click") {
                        guard let point else { return }
                        let action = CodeDebugger.Action.click(x: point.x, y: point.y)
                        if action.allowed(in: lease) {
                            send(action)
                            x = ""
                            y = ""
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(point == nil || snapshot.state != .running || snapshot.viewport == nil)
                }
            } else {
                Text("Capture the current \(viewport.width) × \(viewport.height) viewport.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .task(id: snapshot.screenshot) {
            image = nil
            x = ""
            y = ""
            invalid = false
            guard snapshot.screenshot != nil else { return }
            let decoded = await BrowserFrame.decode(snapshot)
            guard !Task.isCancelled else { return }
            image = decoded
            invalid = decoded == nil
        }
    }

    private func preview(_ capture: CGImage, title: String, size: CodeBrowserViewport) -> some View {
        Image(decorative: capture, scale: 1)
            .resizable()
            .aspectRatio(CGFloat(size.width) / CGFloat(size.height), contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityElement().accessibilityLabel(title)
    }
}
