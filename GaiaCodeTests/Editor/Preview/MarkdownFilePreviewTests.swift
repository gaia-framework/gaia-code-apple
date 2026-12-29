import XCTest
@testable import GaiaCode

final class MarkdownFilePreviewTests: XCTestCase {
    func testNativeFormattingAndInertResources() throws {
        let source = """
        # **Review**

        [Details](https://example.test) and ![Photo](file:///tmp/photo.png)

        > Some *context*

        1. Test
           - Check

        ~~~swift
        print("test")
        ~~~
        """
        let blocks = try XCTUnwrap(MarkdownPage(source)).blocks
        XCTAssertEqual(blocks.count, 6)
        guard blocks.count == 6 else { return }
        XCTAssertEqual(blocks[0].heading, 1)
        XCTAssertEqual(String(blocks[0].text.characters), "Review")
        XCTAssertTrue(blocks[0].text.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
        XCTAssertEqual(String(blocks[1].text.characters), "Details and Photo")
        XCTAssertTrue(blocks[1].text.runs.allSatisfy { $0.link == nil && $0.imageURL == nil })
        XCTAssertTrue(blocks[2].quoted)
        XCTAssertEqual(blocks[3].marker, "1.")
        XCTAssertEqual(blocks[4].depth, 2)
        XCTAssertTrue(blocks[5].code)
        XCTAssertEqual(blocks[5].raw, "~~~swift\nprint(\"test\")\n~~~")
    }

    func testLocalLinksAreRelativeToTheDocumentAndKeepOriginalBytes() throws {
        let source = """
        [Weekly **report**](../reports/last%20week.csv#results) and [page](./layout/index.html)

        | Notes |
        | --- |
        | [Details](Cafe%CC%81.md) |
        """
        let page = try XCTUnwrap(MarkdownPage(source, path: "Docs/Readme.md"))
        let first = try XCTUnwrap(page.blocks.first)
        let destinations = first.text.runs.compactMap(\.link)
        XCTAssertEqual(Set(destinations.compactMap { page.links[$0] }), ["reports/last week.csv", "Docs/layout/index.html"])
        XCTAssertTrue(destinations.allSatisfy { $0.scheme == "gaia-document" })
        let cell = try XCTUnwrap(page.blocks.last?.table.last?.first)
        let target = try XCTUnwrap(cell.runs.compactMap(\.link).first.flatMap { page.links[$0] })
        XCTAssertEqual(Data(target.utf8), Data("Docs/Cafe\u{301}.md".utf8))
        XCTAssertEqual(first.raw, Substring(source.prefix(while: { !$0.isNewline })))
        XCTAssertTrue(try XCTUnwrap(MarkdownPage(source)).links.isEmpty)
    }

    func testPreviewKeepsExternalSensitiveAndAmbiguousPathsInert() throws {
        let directory = FileManager.default.temporaryDirectory
        let scheme = "gaia-document"
        let host = "host"
        let targets = [
            directory.appending(path: "one.md").absoluteString, FixtureServer().origin,
            "\(scheme):/0", "//\(host)/path", directory.appending(path: "source").path(percentEncoded: true),
            "javascript:run", "../../escape.md", "../.env", "../.git/config", "sensitive.pem", "id_rsa",
            "a%5Cb", "%2e%2e/hidden.txt", "a%2fb", "%252e%252e/hidden", "a%00b",
            "app.html?x=1", "#heading", "./Readme.md", "dir//child", "../", "a/..", "..%20/private", ".git./config",
        ]
        let source = targets.map { "[File](\($0))" }.joined(separator: " ") + " ![Picture](image.png)"
        let page = try XCTUnwrap(MarkdownPage(source, path: "Docs/Readme.md"))
        XCTAssertTrue(page.links.isEmpty)
        XCTAssertTrue(page.blocks.flatMap { $0.text.runs }.allSatisfy { $0.link == nil && $0.imageURL == nil })
    }

    func testTableRetainsColumnPositionsAndOriginalMarkup() throws {
        let table = "| Area | Result |\n| --- | --- |\n| | **Pass** |\n| Code | |"
        let block = try XCTUnwrap(MarkdownPage(table)?.blocks.first)
        let cells = block.table.map { $0.map { String($0.characters) } }
        XCTAssertEqual(cells, [["Area", "Result"], ["", "Pass"], ["Code", ""]])
        XCTAssertEqual(block.raw, Substring(table))
    }

    func testBlockEditingOnlyReplacesSelectedOccurrenceAndRejectsStaleDrafts() throws {
        let original = "# Cafe\u{301}\r\n\r\nExample\r\n\r\nExample\r\n"
        let block = try XCTUnwrap(MarkdownPage(original)?.blocks.last)
        var edit = try XCTUnwrap(MarkdownBlockEdit(block, source: original))
        let update = try XCTUnwrap(edit.replace(with: "Result", in: original))
        XCTAssertEqual(Array(update.utf8), Array("# Cafe\u{301}\r\n\r\nExample\r\n\r\nResult\r\n".utf8))
        XCTAssertNil(edit.replace(with: "Lost", in: original))
        XCTAssertNil(MarkdownBlockEdit(block, source: original.precomposedStringWithCanonicalMapping))
        XCTAssertEqual(edit.replace(with: "**Done**", in: update), "# Cafe\u{301}\r\n\r\nExample\r\n\r\n**Done**\r\n")
    }

    func testEditingAHeadingPreservesItsMarkersAndLineEndings() throws {
        let source = "  ##   Before ## \t\r\n\r\nSame text\r\n\r\n# C#"
        let page = try XCTUnwrap(MarkdownPage(source))
        var first = try XCTUnwrap(MarkdownBlockEdit(try XCTUnwrap(page.blocks.first), source: source))
        XCTAssertEqual(first.value, "Before")
        XCTAssertEqual(first.replace(with: "After", in: source), "  ##   After ## \t\r\n\r\nSame text\r\n\r\n# C#")
        var last = try XCTUnwrap(MarkdownBlockEdit(try XCTUnwrap(page.blocks.last), source: source))
        XCTAssertEqual(last.value, "C#")
        XCTAssertEqual(last.replace(with: "Swift", in: source), "  ##   Before ## \t\r\n\r\nSame text\r\n\r\n# Swift")
    }

    func testEditingPageHeadingLeavesTheFenceTableAndUnicodeBytesUntouched() throws {
        let rest = "\r\n\r\n~~~swift\r\nlet name = \"Cafe\u{301}\"\r\n~~~\r\n\r\n|A|B|\r\n|---|---|\r\n|1|2|\r\n"
        let original = "# First" + rest
        let block = try XCTUnwrap(MarkdownPage(original)?.blocks.first)
        var edit = try XCTUnwrap(MarkdownBlockEdit(block, source: original))
        let result = try XCTUnwrap(edit.replace(with: "Second 🌿", in: original))
        XCTAssertEqual(Data(result.utf8), Data(("# Second 🌿" + rest).utf8))
        XCTAssertNil(edit.replace(with: "stale", in: result.precomposedStringWithCanonicalMapping))
    }

    func testLargeInputFallsBackToSource() {
        XCTAssertNil(MarkdownPage(String(repeating: "X", count: 512 * 1024 + 1)))
        XCTAssertNil(MarkdownPage("|a|b|c|d|\n|-|-|-|-|\n" + String(repeating: "|a|b|c|d|\n", count: 260)))
    }
}
