import Foundation

struct BrowserPoint: Equatable {
    static let width = 1280
    static let height = 720

    let x: Int
    let y: Int

    init?(x: String, y: String) {
        guard let x = Int(x), let y = Int(y),
            (0..<Self.width).contains(x), (0..<Self.height).contains(y)
        else { return nil }
        self.x = x
        self.y = y
    }

    init?(location: CGPoint, size: CGSize) {
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite,
            (0..<size.width).contains(location.x), (0..<size.height).contains(location.y)
        else { return nil }
        x = Int(location.x / size.width * CGFloat(Self.width))
        y = Int(location.y / size.height * CGFloat(Self.height))
    }
}
