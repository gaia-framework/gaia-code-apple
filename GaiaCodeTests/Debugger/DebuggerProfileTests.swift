import Foundation
import GaiaSDK
import XCTest

@testable import GaiaCode

final class DebuggerProfileTests: XCTestCase {
    func testReleaseLocalsHintTracksOnlyTheCurrentStop() throws {
        func hint(runtime: String = "dotnet-release", state: String = "paused", locals: Bool = false) throws -> Bool {
            let variables = locals ? #"[{"name":"n","value":"3"}]"# : "[]"
            let json = """
                {"path":"server/Server.csproj","runtime":"\(runtime)","state":"\(state)",
                 "output":"Locals unavailable for this Release frame.","breakpoints":[],
                 "frames":[{"name":"Data.Count","path":"lib/Data.cs","line":5}],"variables":\(variables)}
                """
            return try JSONDecoder().decode(CodeDebugger.self, from: Data(json.utf8)).showReleaseLocalsHint
        }

        XCTAssertTrue(try hint())
        XCTAssertFalse(try hint(runtime: "dotnet"))
        XCTAssertFalse(try hint(state: "running"))
        XCTAssertFalse(try hint(locals: true))
    }

    private func shell(paused: Bool) throws -> CodeShell {
        let debug = paused ? """
            ,"debug":{"path":"index.html","runtime":"browser","state":"paused","output":"",
              "breakpoints":[],"frames":[],"variables":[],
              "points":[{"path":"Card.tsx","line":5,"condition":"count > 2"},
                        {"path":"Clock.tsx","line":2}]}
            """ : ""
        let json = """
            {"id":"qa","revision":"tree","sequence":4,"dap":true,"output":"",
             "adapters":[{"id":"browser","label":"Browser","extensions":[".tsx",".html"],
              "features":["conditional","browser"],"modes":["run"]}]\(debug)}
            """
        return try JSONDecoder().decode(CodeShell.self, from: Data(json.utf8))
    }

    @MainActor
    func testEntryPickerFiltersUnsupportedAndPrivatePathsAndResetsOldLines() throws {
        let lease = try shell(paused: false)
        let adapter = try XCTUnwrap(lease.debugAdapters.first)
        let paths = ["../skip.tsx", ".env/index.html", "web/index.html", "lib/app.tsx", "src/file.cs", ".git/config"]
        XCTAssertEqual(
            DebuggerFilePicker.compatible(paths, extensions: adapter.extensions),
            ["web/index.html", "lib/app.tsx"])
        XCTAssertEqual(
            DebuggerFilePicker.compatible(paths, extensions: adapter.breakpointExtensions(entry: "web/index.html")),
            ["lib/app.tsx"])
        var draft = DebuggerDraft(
            runtime: adapter.runtime, path: "index.html", breakpoints: "10", breakpointPath: "src/Counter.tsx")
        draft.selectEntry("index.html", adapter: adapter)
        XCTAssertEqual(draft.lines, [10])
        draft.selectEntry("../skip.tsx", adapter: adapter)
        XCTAssertEqual(draft.path, "index.html")
        draft.selectEntry("web/index.html", adapter: adapter)
        XCTAssertEqual(draft.path, "web/index.html")
        XCTAssertEqual(draft.lines, [])
        XCTAssertNil(draft.breakpointPath)
    }

    func testLaunchSettingsRevalidateAfterCatalogChange() throws {
        let lease = try shell(paused: false)
        var draft = DebuggerDraft(mode: "test", path: "test.js", breakpoints: "12, 2")
        XCTAssertNil(draft.launch(in: lease))
        draft.reconcile(with: lease.debugAdapters)
        XCTAssertEqual(draft.runtime.rawValue, "browser")
        XCTAssertEqual(draft.mode, "run")
        XCTAssertNil(draft.launch(in: lease))
        draft.path = "index.html"
        XCTAssertEqual(
            draft.launch(in: lease),
            .start(draft.runtime, path: "index.html", lines: [2, 12], mode: "run"))
        let bytes = try JSONEncoder().encode(draft)
        XCTAssertEqual(try JSONDecoder().decode(DebuggerDraft.self, from: bytes), draft)
        XCTAssertNil(draft.launch(in: try shell(paused: true)))
    }

    func testBreakpointSourcePersistsButNeverChangesAnUnrelatedLaunch() throws {
        let lease = try shell(paused: false)
        let original = #"{"runtime":"browser","path":"index.html","mode":"run","breakpoints":"3"}"#
        var draft = try JSONDecoder().decode(DebuggerDraft.self, from: Data(original.utf8))
        XCTAssertNil(draft.breakpointPath)
        draft.breakpointPath = "src/App.tsx"
        let restored = try JSONDecoder().decode(DebuggerDraft.self, from: JSONEncoder().encode(draft))
        XCTAssertEqual(
            restored.launch(in: lease),
            .start(draft.runtime, path: "index.html", lines: [3], mode: "run", breakpointPath: "src/App.tsx"))
        draft.path = "src/Other.tsx"
        XCTAssertEqual(draft.launch(in: lease), .start(draft.runtime, path: draft.path, lines: [3], mode: "run"))
        draft.path = "index.html"
        draft.breakpointPath = "../invalid.tsx"
        XCTAssertNil(draft.launch(in: lease))
        draft.breakpoints = ""
        XCTAssertEqual(draft.launch(in: lease), .start(draft.runtime, path: draft.path, lines: [], mode: "run"))
    }

    func testSwappingFilesDoesNotMoveConditions() throws {
        let lease = try shell(paused: true)
        let snapshot = try XCTUnwrap(lease.debug)
        var draft = BreakpointDraft(path: "Card.tsx", snapshot: snapshot)
        XCTAssertEqual(draft.lines, [5])
        XCTAssertNil(draft.operation(in: lease))
        draft.toggle(3)
        XCTAssertEqual(
            draft.operation(in: lease),
            .fileBreakpoints(path: "Card.tsx", lines: [3, 5], conditions: ["", "count > 2"]))
        draft.toggle(5)
        XCTAssertNil(draft.conditions[5])
        draft = BreakpointDraft(path: "Clock.tsx", snapshot: snapshot)
        XCTAssertEqual(draft.lines, [2])
        XCTAssertTrue(draft.conditions.isEmpty)
        draft.conditions[2] = "foo()"
        XCTAssertNil(draft.operation(in: lease))
        draft.toggle(2)
        XCTAssertEqual(draft.operation(in: lease), .fileBreakpoints(path: "Clock.tsx", lines: [], conditions: []))
    }

    func testPointMappingUsesDisplayedImageBounds() {
        let size = CGSize(width: 320, height: 180)
        XCTAssertEqual(
            BrowserPoint(location: CGPoint(x: 160, y: 90), size: size),
            BrowserPoint(x: "640", y: "360"))
        XCTAssertNil(BrowserPoint(location: CGPoint(x: 320, y: 90), size: size))
        XCTAssertNil(BrowserPoint(location: .zero, size: .zero))
        XCTAssertNil(BrowserPoint(x: "-1", y: "1"))
        XCTAssertNil(BrowserPoint(x: "0", y: "720"))
    }
}
