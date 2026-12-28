import Foundation
import GaiaSDK
import ImageIO

/// The CSS coordinate space comes from the guest. The JPEG can be downsampled.
struct BrowserFrame {
    let viewport: CodeBrowserViewport
    let bounds: CGRect

    init(viewport: CodeBrowserViewport, size: CGSize, zoom: CGFloat = 1, pan: CGSize = .zero) {
        self.viewport = viewport
        let scale = min(size.width / CGFloat(viewport.width), size.height / CGFloat(viewport.height)) * zoom
        let width = CGFloat(viewport.width) * scale
        let height = CGFloat(viewport.height) * scale
        let dx = max(0, (width - size.width) / 2)
        let dy = max(0, (height - size.height) / 2)
        bounds = CGRect(x: (size.width - width) / 2 + min(dx, max(-dx, pan.width)),
                        y: (size.height - height) / 2 + min(dy, max(-dy, pan.height)),
                        width: width, height: height)
    }

    func point(_ location: CGPoint) -> BrowserPoint? {
        BrowserPoint(location: CGPoint(x: location.x - bounds.minX, y: location.y - bounds.minY),
                     size: bounds.size, viewport: viewport)
    }

    func scroll(at location: CGPoint, translation: CGSize) -> CodeBrowserInput? {
        guard let point = point(location), translation.width.isFinite, translation.height.isFinite else { return nil }
        let dx = (-translation.width * CGFloat(viewport.width) / bounds.width).rounded()
        let dy = (-translation.height * CGFloat(viewport.height) / bounds.height).rounded()
        guard dx != 0 || dy != 0 else { return nil }
        return .scroll(x: point.x, y: point.y,
                       deltaX: Int(max(-1200, min(1200, dx))), deltaY: Int(max(-1200, min(1200, dy))))
    }

    static func decode(_ snapshot: CodeDebugger) async -> CGImage? {
        await decode { snapshot.capture }
    }

    static func decode(jpeg encoded: String) async -> CGImage? {
        await decode { Data(base64Encoded: encoded) }
    }

    static func decode(_ evidence: CodeDebugEvidence) async -> CGImage? {
        await decode(maxPixelSize: 1600) { evidence.capture }
    }

    private static func decode(maxPixelSize: Int = 3072, _ capture: @escaping @Sendable () -> Data?) async -> CGImage? {
        let task = Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard !Task.isCancelled, let jpeg = capture(),
                  let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
                  CGImageSourceGetType(source) as String? == "public.jpeg",
                  let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = info[kCGImagePropertyPixelWidth] as? Int,
                  let height = info[kCGImagePropertyPixelHeight] as? Int,
                  (1...8192).contains(width), (1...8192).contains(height),
                  width * height <= 33_554_432, !Task.isCancelled
            else { return nil }
            let options = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
            ] as CFDictionary
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
        }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }
}
