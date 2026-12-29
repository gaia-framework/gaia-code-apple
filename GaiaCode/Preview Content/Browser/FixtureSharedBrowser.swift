#if DEBUG
import Foundation
import CoreGraphics
import ImageIO

/// Local data only. No external page, user profile, or microphone is opened.
struct FixtureSharedBrowser {
    static let enabled = CommandLine.arguments.contains("--fixture-shared-browser")
    private let siteOrigin: String

    init(host: String = "example.test") {
        siteOrigin = "https://\(host)"
    }

    private var awaitingBrowser = CommandLine.arguments.contains("--fixture-awaiting-browser")
    private var version = 0
    private var open = false
    private var agent = false
    private var alternate = false
    private var secondTab = false
    private var events: [[String: String]] = []
    private var address = "index.html"
    private var target = "files"
    private var width = 800
    private var height = 600

    var activity: [String: Any]? {
        guard open else { return nil }
        return ["target": target, "controller": agent ? "agent" : "human",
                "title": events.last?["title"] ?? "Open browser", "count": events.count]
    }

    private var targets: [[String: Any]] {
        [
            ["id": "files", "label": "Task files", "kind": "workspace"],
            ["id": "site", "label": "Private browser", "kind": "private", "origins": [siteOrigin]],
            ["id": "chrome", "label": "Chrome on the lab PC", "kind": "chrome"],
            ["id": "desktop", "label": "Lab display", "kind": "computer"]
        ]
    }

    mutating func reply(_ payload: [String: Any]) throws -> [String: Any] {
        guard let op = payload["op"] as? String else { throw URLError(.badURL) }
        if op == "list" {
            if awaitingBrowser {
                awaitingBrowser = false
                return ["targets": []]
            }
            var response: [String: Any] = ["targets": targets]
            if open { response["session"] = snapshot }
            return response
        }

        if op == "open" {
            guard !open, let id = payload["targetId"] as? String else { throw URLError(.badURL) }
            target = id
            open = true
            alternate = false
            secondTab = target == "chrome"
            if secondTab { address = siteOrigin }
            agent = false
            events = []
        } else {
            guard open, payload["id"] as? String == "lab" else { throw URLError(.badURL) }
            if op == "read" { return snapshot }
            guard payload["version"] as? Int == version, actions.contains(op) else { throw URLError(.badURL) }
        }

        switch op {
        case "release": agent = true
        case "takeover": agent = false
        case "newTab":
            secondTab = true
            alternate = true
        case "selectTab":
            alternate = payload["tabId"] as? String == "two"
        case "closeTab":
            secondTab = false
            alternate = false
        case "close":
            open = false
            return ["closed": true]
        default: break
        }
        if let value = payload["address"] as? String { address = value }
        if let value = payload["width"] as? Int { width = value }
        if let value = payload["height"] as? Int { height = value }
        version += 1
        let descriptions = ["open": "Opened the task page", "click": "Clicked the page",
                            "release": "Gave control to the agent", "takeover": "Took control",
                            "text": "Typed into the page", "newTab": "Opened a new tab"]
        events.append(["id": String(version), "actor": "human", "at": Date().ISO8601Format(),
                       "title": descriptions[op] ?? op.capitalized])
        return snapshot
    }

    private var actions: [String] {
        if agent { return ["takeover", "close"] }
        if target == "chrome" { return ["close", "click", "scroll", "key", "text", "selectTab", "release"] }
        return ["close", "click", "scroll", "key", "text", "back", "forward", "reload", "navigate",
                "resize", "newTab", "selectTab", "closeTab", "release"]
    }

    private var snapshot: [String: Any] {
        var tabs: [[String: Any]] = [["id": "one", "title": "Calendar", "active": !alternate]]
        if secondTab { tabs.append(["id": "two", "title": "Timeline", "active": alternate]) }
        let info = targets.first(where: { $0["id"] as? String == target }) ?? targets[0]
        return [
            "id": "lab", "version": version, "targetId": target, "kind": info["kind"] ?? "workspace",
            "label": info["label"] ?? "Browser", "controller": agent ? "agent" : "human",
            "address": address, "width": width, "height": height, "actions": actions,
            "events": events, "agentAllowed": true, "tabs": tabs, "jpeg": Self.image
        ]
    }

    static let image: String = {
        let data = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil),
              let graphics = CGContext(data: nil, width: 640, height: 480, bitsPerComponent: 8, bytesPerRow: 0,
                                       space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return "" }
        graphics.setFillColor(CGColor(gray: 0.98, alpha: 1))
        graphics.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
        graphics.setFillColor(CGColor(red: 0.12, green: 0.24, blue: 0.52, alpha: 1))
        graphics.fill(CGRect(x: 0, y: 400, width: 640, height: 80))
        for (index, value) in [194, 145, 250, 208, 301, 123, 94].enumerated() {
            graphics.setFillColor(CGColor(red: 0.22, green: 0.54, blue: 0.87, alpha: 1))
            graphics.fill(CGRect(x: 50 + index * 80, y: 35, width: 58, height: value))
        }
        guard let frame = graphics.makeImage() else { return "" }
        CGImageDestinationAddImage(output, frame, nil)
        guard CGImageDestinationFinalize(output) else { return "" }
        return data.base64EncodedString()
    }()
}
#endif
