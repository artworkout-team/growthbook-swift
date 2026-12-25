import XCTest
@testable import GrowthBook

/// `JSON.init(from:)` tries types in order of frequency. These cases pin the type and the exact value each JSON
/// literal decodes to, because the order of the numeric attempts decides them.
final class JSONDecodingTests: XCTestCase {

    private func decode(_ text: String) throws -> JSON {
        try JSONDecoder().decode(JSON.self, from: Data(text.utf8))
    }

    private func encode(_ json: JSON) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(json), as: UTF8.self)
    }

    /// Signed 64-bit first, then unsigned, then floating point: "q", "Q" and "d" in `NSNumber.objCType`.
    func testNumbersKeepTheirRepresentation() throws {
        let cases: [(text: String, objCType: String, value: NSNumber)] = [
            ("0", "q", 0),
            ("1", "q", 1),
            ("-1", "q", -1),
            ("1.0", "q", 1),
            ("1e2", "q", 100),
            ("-0.0", "q", 0),
            ("128", "q", 128),
            ("9007199254740993", "q", NSNumber(value: Int64(9_007_199_254_740_993))),
            ("9223372036854775807", "q", NSNumber(value: Int64.max)),
            ("-9223372036854775808", "q", NSNumber(value: Int64.min)),
            ("9223372036854775808", "Q", NSNumber(value: UInt64(9_223_372_036_854_775_808))),
            ("18446744073709551615", "Q", NSNumber(value: UInt64.max)),
            ("18446744073709551616", "d", NSNumber(value: 18_446_744_073_709_551_616.0)),
            ("-9223372036854775809", "d", NSNumber(value: -9_223_372_036_854_775_808.0)),
            ("1.5", "d", 1.5),
            ("1e-2", "d", 0.01),
            ("1e300", "d", 1e300)
        ]
        for (text, objCType, value) in cases {
            let json = try decode(text)
            XCTAssertEqual(json.type, .number, text)
            let number = try XCTUnwrap(json.number, text)
            XCTAssertEqual(String(cString: number.objCType), objCType, text)
            XCTAssertEqual(number.compare(value), .orderedSame, text)
        }
    }

    func testBoolIsNotANumberAndAStringIsNotParsed() throws {
        XCTAssertEqual(try decode("true").type, .bool)
        XCTAssertEqual(try decode("false").type, .bool)
        XCTAssertEqual(try decode("true").bool, true)
        XCTAssertNotEqual(try decode("true"), try decode("1"))
        XCTAssertNotEqual(try decode("false"), try decode("0"))
        for text in ["1", "true", "null", "NaN", ""] {
            let json = try decode("\"\(text)\"")
            XCTAssertEqual(json.type, .string, text)
            XCTAssertEqual(json.string, text)
        }
    }

    func testNullAndUndecodableNumbersAreNull() throws {
        XCTAssertEqual(try decode("null").type, .null)
        // Beyond Double: the value is dropped, its siblings stay.
        XCTAssertEqual(try decode("[1e400, 2]").array?.map(\.type), [.null, .number])
    }

    /// Containers hold plain Foundation-compatible values, never nested `JSON`, at any depth.
    func testNestedValuesAreUnwrappedAndRoundTrip() throws {
        let text = #"{"a":[1,1.5,true,null,"s",[],{}],"b":{"c":{"d":[[{"e":18446744073709551615}]]}}}"#
        let json = try decode(text)

        let list = try XCTUnwrap(json.object as? [String: Any])["a"] as? [Any]
        XCTAssertEqual(list?.count, 7)
        XCTAssertFalse(try XCTUnwrap(list).contains { $0 is JSON })
        XCTAssertTrue(try XCTUnwrap(list)[2] is Bool)
        XCTAssertTrue(try XCTUnwrap(list)[3] is NSNull)
        XCTAssertEqual(json["b"]["c"]["d"][0][0]["e"].uInt64, .max)
        XCTAssertEqual(json, try JSON(data: Data(text.utf8)))
        XCTAssertEqual(try encode(json), text)
    }

    func testTruncatedDocumentThrows() {
        let text = #"{"a":[1,{"b":"c"}]}"#
        for length in 0..<text.count {
            XCTAssertThrowsError(try decode(String(text.prefix(length))), "prefix \(length)")
        }
    }
}
