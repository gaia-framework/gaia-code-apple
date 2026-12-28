#if DEBUG
import CoreGraphics
import CoreText
import Foundation
import GaiaSDK
import ImageIO

/// SampleDocuments serializes these synthetic responses on its URL loading queue.
/// No guest code runs and the in-memory checkout stays untouched.
struct FixtureBrowser {
    static let enabled = CommandLine.arguments.contains("--fixture-browser")
    private var id = ""
    private var revision = ""
    private var sequence = 0
    private var dedicated = false
    private var path = ""
    private var state = "ended"
    private var viewport = CodeBrowserViewport.legacy
    private var counter = 0
    private var text = ""
    private var event = "Ready"

    mutating func respond(_ body: [String: Any], version: Int) throws -> [String: Any] {
        let op = body["op"] as? String
        if op == "open" {
            guard body["version"] as? Int == version else { throw URLError(.badServerResponse) }
            if id.isEmpty {
                id = UUID().uuidString
                revision = "sample-\(version)"
                dedicated = body["debugOnly"] as? Bool == true && !CommandLine.arguments.contains("--fixture-shared-terminal")
            }
        } else {
            guard !id.isEmpty, body["id"] as? String == id else { throw URLError(.badServerResponse) }
            switch op {
            case "read":
                if state == "starting" { state = "running" }
            case "close":
                self = Self()
                return ["closed": true]
            case "debug", "line":
                guard (op == "debug" || !dedicated), body["sequence"] as? Int == sequence else { throw URLError(.badServerResponse) }
                if op == "debug" { try debug(body) }
                sequence += 1
            default: throw URLError(.unsupportedURL)
            }
        }
        let adapter: [String: Any] = [
            "id": "browser", "label": "Browser", "modes": ["run"],
            "extensions": [".html", ".js", ".jsx", ".ts", ".tsx"],
            "features": ["browser", "browserInput", "browserViewport"]
        ]
        var result: [String: Any] = [
            "id": id, "sequence": sequence, "revision": revision, "output": dedicated ? "" : "Calendar terminal ready",
            "debugOnly": dedicated, "idleTimeoutSeconds": 1800, "dap": true, "adapters": [adapter]
        ]
        if !path.isEmpty {
            var snapshot: [String: Any] = [
                "state": state, "runtime": "browser", "path": path, "output": "",
                "breakpoints": [], "frames": [], "variables": [], "browserInput": true,
                "viewportWidth": viewport.width, "viewportHeight": viewport.height
            ]
            if state == "running" {
                let value = text.isEmpty ? "(empty)" : text
                snapshot["page"] = "Calendar · Counter \(counter) · Text \(value) · \(event) · \(viewport.width) × \(viewport.height)"
                snapshot["screenshot"] = try frame()
            }
            result["debug"] = snapshot
        }
        return result
    }

    private mutating func debug(_ body: [String: Any]) throws {
        let action = body["action"] as? String
        let operation = action == "browserInput" ? body["operation"] as? String : action
        switch operation {
        case "start":
            guard let entry = body["path"] as? String, ["index.html", "launch.html", "App.tsx"].contains(entry),
                  body["runtime"] as? String == "browser", state == "ended" else { throw URLError(.badServerResponse) }
            path = entry
            state = "starting"
            counter = 0
            text = ""
            event = "Ready"
            fallthrough
        case "resize":
            viewport = .init(width: body["width"] as? Int ?? 1280, height: body["height"] as? Int ?? 720)
        case "stop": state = "ended"
        case "capture": break
        case "click":
            counter += 1
            event = "Click"
        case "text":
            text += body["text"] as? String ?? ""
            event = "Typing"
        case "key":
            event = body["key"] as? String ?? ""
            if event == "Backspace", !text.isEmpty { text.removeLast() }
            if event == "Space" { text += " " }
        case "back", "forward", "scroll", "reload": event = operation?.capitalized ?? ""
        default: throw URLError(.unsupportedURL)
        }
    }

    private func frame() throws -> String {
        let scale = min(2, 2048 / CGFloat(max(viewport.width, viewport.height)))
        let fit = min(1, CGFloat(viewport.width) / 320, CGFloat(viewport.height) / 340)
        let width = CGFloat(viewport.width) / fit
        let height = CGFloat(viewport.height) / fit
        guard let context = CGContext(data: nil, width: Int(CGFloat(viewport.width) * scale),
            height: Int(CGFloat(viewport.height) * scale), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw URLError(.cannotDecodeContentData) }
        context.scaleBy(x: scale * fit, y: scale * fit)
        let ink = CGColor(red: 0.07, green: 0.16, blue: 0.18, alpha: 1)
        let teal = CGColor(red: 0.02, green: 0.42, blue: 0.35, alpha: 1)
        let mint = CGColor(red: 0.89, green: 0.97, blue: 0.94, alpha: 1)
        let white = CGColor(gray: 1, alpha: 1)
        let span = min(width - 40, 560)
        let left = (width - span) / 2
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: CGColor, _ radius: CGFloat = 12) {
            context.setFillColor(color)
            context.addPath(CGPath(roundedRect: CGRect(x: left + x, y: height - y - h, width: w, height: h),
                                   cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
        }
        func label(_ value: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: CGColor, bold: Bool = false) {
            let face = CTFontCreateWithName((bold ? "HelveticaNeue-Bold" : "HelveticaNeue") as CFString, size, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: value, attributes: [
                .init(kCTFontAttributeName as String): face, .init(kCTForegroundColorAttributeName as String): color
            ]))
            context.textPosition = CGPoint(x: left + x, y: height - y - size)
            CTLineDraw(line, context)
        }
        context.setFillColor(white)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        label("CALENDAR", 0, 26, 12, teal, bold: true)
        label("Weekly planner", 0, 47, 30, ink, bold: true)
        box(0, 103, span, 94, mint)
        label("Events added", 16, 118, 14, teal)
        label(String(counter), 16, 139, 32, ink, bold: true)
        box(span - 131, 129, 115, 42, teal)
        label("+  Add event", span - 117, 141, 15, white, bold: true)
        label("Event title", 0, 223, 14, ink, bold: true)
        box(0, 251, span, 48, teal)
        box(2, 253, span - 4, 44, white, 10)
        label(text.isEmpty ? "Name your event" : String(text.suffix(14)), 14, 265, 16, text.isEmpty ? teal : ink)
        label(event, 0, 310, 13, teal)
        for (index, title) in ["09:00    Design review", "11:30    Team lunch", "14:00    Weekly planning"].enumerated() {
            let top = CGFloat(374 + index * 59)
            box(0, top, 4, 31, teal, 2)
            label(title, 16, top + 5, 16, ink)
        }
        let data = NSMutableData()
        guard let image = context.makeImage(),
              let encoder = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)
        else { throw URLError(.cannotDecodeContentData) }
        CGImageDestinationAddImage(encoder, image, [kCGImageDestinationLossyCompressionQuality: 0.87] as CFDictionary)
        guard CGImageDestinationFinalize(encoder) else { throw URLError(.cannotDecodeContentData) }
        return data.base64EncodedString()
    }
}
#endif
