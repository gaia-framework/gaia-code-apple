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
