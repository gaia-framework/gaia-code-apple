import Foundation
@testable import GaiaCodeReview
import GaiaSDK
import XCTest
@testable import GaiaCode

extension CodingTurnModelTests {
    func testMenuTitlesDistinguishProviderAliases() {
        let sol = "openai/gpt-6.2-sol"
        let flash = "google/gemini-3.5-flash"
        let titles = CodeModelTitles().titles(for: [sol, flash])
        XCTAssertEqual(titles[sol], "GPT-6.2 Sol")
        XCTAssertEqual(titles[flash], "Gemini 3.5 Flash")
        let alias = "other/gpt-6.2-sol"
        let aliases = CodeModelTitles().titles(for: [sol, alias, sol])
        XCTAssertEqual(aliases[sol], sol)
        XCTAssertEqual(aliases[alias], alias)
    }

    func testLargeCatalogKeepsAllDistinctProviderChoices() {
        let models = (0..<5000).map { "provider-\($0)/gpt-6.2-sol" }
        let titles = CodeModelTitles().titles(for: models)
        XCTAssertEqual(titles.count, models.count)
        XCTAssertTrue(models.allSatisfy { titles[$0] == $0 })
    }
}
