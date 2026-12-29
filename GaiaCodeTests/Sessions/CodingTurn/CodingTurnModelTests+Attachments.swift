import Foundation
@testable import GaiaCodeReview
import GaiaSDK
import XCTest
@testable import GaiaCode

extension CodingTurnModelTests {
    func testAttachmentOnlyDraftSurvivesNavigationButNeverRegrant() throws {
        let browser = SessionBrowserViewModel()
        let task = try session()
        let chart = try CodeAttachmentFile(name: "Chart.png", mimeType: "image/png", data: Data([1]))
        browser.catalog = try grants()
        browser.show(task)
        try browser.panes.coding.media.append([chart], kinds: [.image])

        browser.selected = nil
        browser.selected = "other"
        XCTAssertTrue(browser.panes.coding.media.ids.isEmpty)
        browser.selected = task.id
        XCTAssertEqual(browser.panes.coding.media.ids, [chart.id])

        browser.selected = nil
        browser.catalog = try grants(target: "other")
        browser.catalog = try grants()
        browser.show(task)
        XCTAssertTrue(browser.panes.coding.media.ids.isEmpty)
    }

    func testQueueRetryReusesAttachmentsWithoutSteeringOrDiscardingTheDraft() async throws {
        let model = CodingTurnModel()
        let api = TurnFixture()
        let catalog = try grants(steering: true)
        let active = try session("running", attempt: "a", controls: .init(steerable: true))
        let chart = try CodeAttachmentFile(name: "Chart.png", mimeType: "image/png", data: Data([1]))
        model.draft = "Explain this chart."
        try model.media.append([chart], kinds: [.image])

        model.choose("deep", for: active, catalog: catalog)
        XCTAssertNil(model.begin(active, catalog: catalog, hasEdits: false))
        model.choose("swift", for: active, catalog: catalog)
        XCTAssertFalse(model.canSteer(active, catalog: catalog, hasEdits: false))
        let first = try XCTUnwrap(model.begin(active, catalog: catalog, hasEdits: false))
        await model.submit(first, using: api, catalog: catalog)

        XCTAssertEqual(model.media.ids, [chart.id])
        XCTAssertEqual(model.draft, "Explain this chart.")
        let retry = try XCTUnwrap(model.begin(active, catalog: catalog, hasEdits: false, replay: true))
        api.result = .success(try session("running", version: 2, attempt: "a", controls: .init(pending: first.prompt)))
        await model.submit(retry, using: api, catalog: catalog)

        XCTAssertEqual(api.calls.map(\.route), ["queue", "queue"])
        XCTAssertEqual(api.calls.map(\.id), [first.id, first.id])
        XCTAssertEqual(api.files, [[chart.id], [chart.id]])
        XCTAssertFalse(model.media.occupied)
        XCTAssertTrue(model.draft.isEmpty)
    }

    func testRemovingAnAttachmentBeforeDeliveryPreventsSendingIt() async throws {
        let model = CodingTurnModel()
        let api = TurnFixture()
        let catalog = try grants()
        let session = try session()
        let chart = try CodeAttachmentFile(name: "Chart.png", mimeType: "image/png", data: Data([1]))
        model.draft = "Explain this chart."
        try model.media.append([chart], kinds: [.image])
        let request = try XCTUnwrap(model.begin(session, catalog: catalog, hasEdits: false))

        model.media.clear()
        await model.submit(request, using: api, catalog: catalog)

        XCTAssertTrue(api.calls.isEmpty)
        XCTAssertEqual(model.draft, "Explain this chart.")
        XCTAssertNotNil(model.failure)
    }
}
