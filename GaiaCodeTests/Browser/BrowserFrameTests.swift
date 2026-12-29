import GaiaSDK
import XCTest
@testable import GaiaCode

final class BrowserFrameTests: XCTestCase {
    func testSavedBrowserCaptureUsesBoundedJPEGDecoder() async throws {
        func evidence(_ jpeg: String) throws -> CodeDebugEvidence {
            let fields = ["label": "Workspace preview", "revision": "123abc", "jpeg": jpeg]
            return try JSONDecoder().decode(CodeDebugEvidence.self, from: JSONSerialization.data(withJSONObject: fields))
        }
        let frame = await BrowserFrame.decode(try evidence(FixtureSharedBrowser.image))
        XCTAssertEqual(frame?.width, 640)
        XCTAssertEqual(frame?.height, 480)
        let url = FixtureServer(host: "example.invalid").origin + "/image.jpg"
        let marker = Data([0xFF, 0xD8, 0xFF]).base64EncodedString()
        for invalid in [url, marker, marker + String(repeating: "A", count: 499_996)] {
            let image = await BrowserFrame.decode(try evidence(invalid))
            XCTAssertNil(image)
        }
    }

    func testRejectsPillarboxAndLetterboxAndMapsLastPixel() {
        let portrait = CodeBrowserViewport(width: 390, height: 844)
        let frame = BrowserFrame(viewport: portrait, size: CGSize(width: 800, height: 422))
        XCTAssertNil(frame.point(CGPoint(x: 302, y: 211)))
        XCTAssertNil(frame.point(CGPoint(x: 498, y: 211)))
        XCTAssertEqual(frame.point(CGPoint(x: 400, y: 211)), BrowserPoint(x: "195", y: "422", viewport: portrait))
        XCTAssertEqual(frame.point(CGPoint(x: 497.49, y: 421.99)), BrowserPoint(x: "389", y: "843", viewport: portrait))
        let landscape = BrowserFrame(viewport: .legacy, size: CGSize(width: 640, height: 640))
        XCTAssertNil(landscape.point(CGPoint(x: 100, y: 139)))
        XCTAssertNil(landscape.point(CGPoint(x: 100, y: 500)))
        XCTAssertEqual(landscape.point(CGPoint(x: 0, y: 140)), BrowserPoint(x: "0", y: "0"))
        XCTAssertNil(BrowserFrame(viewport: .legacy, size: .zero).point(.zero))
    }

    func testLocalZoomAndClampedPanKeepGuestCoordinates() {
        let frame = BrowserFrame(viewport: .legacy, size: CGSize(width: 640, height: 360),
                                 zoom: 2, pan: CGSize(width: -500, height: 800))
        XCTAssertEqual(frame.bounds, CGRect(x: -640, y: 0, width: 1280, height: 720))
        XCTAssertEqual(frame.point(.zero), BrowserPoint(x: "640", y: "0"))
        XCTAssertEqual(frame.scroll(at: .zero, translation: CGSize(width: 4, height: -20)),
                       .scroll(x: 640, y: 0, deltaX: -4, deltaY: 20))
    }

    func testScrollClampsBothAxesAndDiscardsInvalidGestures() {
        let frame = BrowserFrame(viewport: .legacy, size: CGSize(width: 320, height: 180))
        XCTAssertEqual(frame.scroll(at: .zero, translation: CGSize(width: -500, height: 500)),
                       .scroll(x: 0, y: 0, deltaX: 1200, deltaY: -1200))
        XCTAssertNil(frame.scroll(at: .zero, translation: .zero))
        XCTAssertNil(frame.scroll(at: .zero, translation: CGSize(width: CGFloat.nan, height: 1)))
        XCTAssertNil(frame.scroll(at: CGPoint(x: -1, y: 1), translation: CGSize(width: 1, height: 1)))
    }
}
