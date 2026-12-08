import XCTest
@testable import NetScopeCore

final class VendorCSVStreamingTests: XCTestCase {
    func testCSVRetainsQuotedUnicodeAndLineBreaksWhileRemovingBOM() {
        let text = "\u{FEFF}name,notes\r\u{FEFF}\n" +
            "\"日本語\",\"a\"\u{FEFF}\"b\r\nc\"\r" +
            "\"é\",\"\u{FEFF}北京\"\n" +
            "registry,\"\u{200C}Room, Floor 2\"\nlast,"
        XCTAssertEqual(CSV.parse(text), [
            ["name", "notes"], ["日本語", "a\"b\r\nc"], ["é", "北京"],
            ["registry", "\u{200C}Room, Floor 2"], ["last", ""]
        ])
        XCTAssertEqual(CSV.parse("\n"), [[""]])
        XCTAssertEqual(CSV.parse("\u{FEFF}"), [])
    }

    func testVendorImportAcceptsReorderedColumnsAndPreservesOverrideRules() throws {
        var db = VendorDatabase()
        try db.load(csv: "organization name,address,ASSIGNMENT\r\n" +
            "\" First, Inc. \",\"an\r\naddress\",001122\r\n" +
            "Later,,001122\r\n\"東京, Inc.\",,0011223\r\n" +
            "Ignored,,invalid\r\nShort row")
        XCTAssertEqual(db.count, 2)
        XCTAssertEqual(db.vendor(for: "00:11:22:40:00:00"), "Later")
        XCTAssertEqual(db.vendor(for: "00:11:22:30:00:00"), "東京, Inc.")
        XCTAssertThrowsError(try db.load(csv: "unrelated,header\r\nNew,001122"))
        XCTAssertEqual(db.vendor(for: "00:11:22:40:00:00"), "Later")
    }
}
