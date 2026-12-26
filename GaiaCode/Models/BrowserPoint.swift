import Foundation
import GaiaSDK

struct BrowserPoint: Equatable {
    static let width = 1280
    static let height = 720

    let x: Int
    let y: Int

    init?(x: String, y: String, viewport: CodeBrowserViewport = .legacy) {
        guard let x = Int(x), let y = Int(y),
            (0..<viewport.width).contains(x), (0..<viewport.height).contains(y)
        else { return nil }
        self.x = x
        self.y = y
    }

    init?(location: CGPoint, size: CGSize, viewport: CodeBrowserViewport = .legacy) {
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite,
            (0..<size.width).contains(location.x), (0..<size.height).contains(location.y)
        else { return nil }
        x = min(viewport.width - 1, Int(location.x / size.width * CGFloat(viewport.width)))
        y = min(viewport.height - 1, Int(location.y / size.height * CGFloat(viewport.height)))
    }
}
