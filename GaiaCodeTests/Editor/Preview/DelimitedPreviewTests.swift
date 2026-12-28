import XCTest
@testable import GaiaCode

final class DelimitedPreviewTests: XCTestCase {
    func testPreservesFieldsAndAllLineEndings() throws {
        let source = "\u{feff}City,Note,ID\r\n\"Córdoba, AR\",\"He said \"\"hi\"\"\r\nagain\",007\r🍐,\n\n,a,"
        let table = try DelimitedTable(source: source, delimiter: ",")
        XCTAssertEqual(table.rows, [
            ["City", "Note", "ID"], ["Córdoba, AR", "He said \"hi\"\r\nagain", "007"],
            ["🍐", ""], [""], ["", "a", ""]
        ])
        XCTAssertEqual(table.columnCount, 3)
        XCTAssertFalse(table.truncated)
    }

    func testTSVAndFormulasRemainLiteral() throws {
        let table = try DelimitedTable(source: "=1+2\t\"a\tb\"\t +07\t\"\"\n", delimiter: "\t")
        XCTAssertEqual(table.rows, [["=1+2", "a\tb", " +07", ""]])
        XCTAssertTrue(try DelimitedTable(source: "", delimiter: ",").rows.isEmpty)
        XCTAssertEqual(try DelimitedTable(source: "a,", delimiter: ",").rows, [["a", ""]])
    }

    func testInvalidQuotesCannotShiftCells() {
        for source in ["\"missing", "mid\"field", "\"closed\"oops", "\"unclosed\"\""] {
            XCTAssertThrowsError(try DelimitedTable(source: source, delimiter: ","))
        }
    }

    func testWideTallAndOversizedSourcesAreBounded() throws {
        let wide = try DelimitedTable(source: String(repeating: ",", count: 512) + "\nnext,line", delimiter: ",")
        XCTAssertTrue(wide.truncated)
        XCTAssertEqual(wide.columnCount, 128)
        XCTAssertEqual(wide.rows.last, ["next", "line"])
        let tall = try DelimitedTable(source: String(repeating: "a\n", count: 5001), delimiter: ",")
        XCTAssertTrue(tall.truncated)
        XCTAssertEqual(tall.rows.count, 5000)
        XCTAssertThrowsError(try DelimitedTable(source: String(repeating: "a", count: 4_194_305), delimiter: ","))
    }

    func testColumnReferences() {
        XCTAssertEqual([0, 25, 26, 51, 52, 127].map(DelimitedTable.columnName), ["A", "Z", "AA", "AZ", "BA", "DX"])
    }
}
