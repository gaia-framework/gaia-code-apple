import GaiaSDK
import XCTest

@testable import GaiaCode

final class DebuggerDraftTests: XCTestCase {
    func testBreakpoints() {
        var draft = DebuggerDraft()
        XCTAssertEqual(draft.lines, [])
        for text in ["1,1", "3,0", "12,-1", "1,1000001", "2,", "run", "1\n2"] {
            draft.breakpoints = text
            XCTAssertNil(draft.lines)
        }
        draft.breakpoints = "23, 3"
        XCTAssertEqual(draft.lines, [3, 23])
    }

    private func snapshot(line: Int) throws -> CodeDebugger {
        let json = """
            {"path":"index.html","runtime":"browser","state":"paused","output":"",
             "breakpoints":[],"frames":[],"variables":[],
             "points":[{"path":"App.tsx","line":\(line),"condition":"count > 2"},
                       {"path":"Clock.tsx","line":8}]}
            """
        return try JSONDecoder().decode(CodeDebugger.self, from: Data(json.utf8))
    }

    func testReselectingBreakpointFileKeepsEditsAndSwitchRequiresConsent() throws {
        let paused = try snapshot(line: 3)
        var editor = BreakpointEditor()
        XCTAssertTrue(editor.open("App.tsx", in: paused))
        editor.draft.conditions[3] = "count > 5"
        XCTAssertTrue(editor.hasEdits)
        XCTAssertTrue(editor.open("App.tsx", in: paused))
        XCTAssertFalse(editor.open("Clock.tsx", in: paused))
        XCTAssertEqual(editor.draft.path, "App.tsx")
        XCTAssertEqual(editor.draft.conditions[3], "count > 5")
        XCTAssertTrue(editor.open("Clock.tsx", in: paused, discardingEdits: true))
        XCTAssertEqual(editor.draft.lines, [8])
        XCTAssertTrue(editor.draft.conditions.isEmpty)
        XCTAssertFalse(editor.hasEdits)
    }

    func testSnapshotPreservesPartialBreakpointsUntilConfirmed() throws {
        var editor = BreakpointEditor()
        XCTAssertTrue(try editor.open("App.tsx", in: snapshot(line: 3)))
        editor.draft.numbers = "4,"
        editor.refresh(from: try snapshot(line: 5))
        XCTAssertEqual(editor.draft.numbers, "4,")
        XCTAssertTrue(editor.hasEdits)
        editor.draft.numbers = "4"
        editor.draft.conditions[4] = "count > 2"
        editor.refresh(from: try snapshot(line: 4))
        XCTAssertFalse(editor.hasEdits)
        XCTAssertNil(editor.draft.conditions[3])
        editor.refresh(from: try snapshot(line: 9))
        XCTAssertEqual(editor.draft.lines, [9])
    }

    @MainActor
    func testCannotApplyUntilAllChoicesConfirmed() async throws {
        let payload =
            #"{"base":"start","head":"commit","target":"tip","commits":2,"ready":false,"conflicts":[{"id":"one","kind":"text","paths":["a"]}]}"#
        let preview = try JSONDecoder().decode(CodeRebasePreview.self, from: Data(payload.utf8))
        let ready = try JSONDecoder().decode(
            CodeRebasePreview.self,
            from: Data(#"{"base":"start","head":"commit","target":"tip","commits":2,"ready":true,"conflicts":[]}"#.utf8)
        )
        var count = 0
        let model = RebaseViewModel(
            load: { preview },
            resolve: { choices in
                XCTAssertEqual(choices, [.init(id: "one", side: .target)])
                return ready
            }, apply: { count += 1 })
        await model.start()
        XCTAssertFalse(model.canContinue)
        _ = await model.approve()
        XCTAssertEqual(count, 0)
        model.selections["one"] = .target
        await model.previewChoices()
        XCTAssertTrue(model.canContinue)
        XCTAssertEqual(count, 0)
        _ = await model.approve()
        _ = await model.approve()
        XCTAssertEqual(count, 1)
    }
}
