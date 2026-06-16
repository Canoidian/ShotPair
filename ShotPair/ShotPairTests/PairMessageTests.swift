import XCTest
@testable import ShotPair

final class PairMessageTests: XCTestCase {

    private func roundTrip(_ msg: PairMessage) throws -> PairMessage {
        let data = try JSONEncoder().encode(msg)
        return try JSONDecoder().decode(PairMessage.self, from: data)
    }

    private func assertEqual(_ a: PairMessage, _ b: PairMessage, file: StaticString = #filePath, line: UInt = #line) {
        switch (a, b) {
        case (.capture(let lid), .capture(let rid)):
            XCTAssertEqual(lid, rid, file: file, line: line)
        case (.photo(let lid, let ljpeg), .photo(let rid, let rjpeg)):
            XCTAssertEqual(lid, rid, file: file, line: line)
            XCTAssertEqual(ljpeg, rjpeg, file: file, line: line)
        case (.axisChange(let laxis), .axisChange(let raxis)):
            XCTAssertEqual(laxis, raxis, file: file, line: line)
        default:
            XCTFail("PairMessage cases differ", file: file, line: line)
        }
    }

    func testCaptureRoundTrip() throws {
        let id = UUID()
        let decoded = try roundTrip(.capture(triggerID: id))
        assertEqual(decoded, .capture(triggerID: id))
    }

    func testPhotoRoundTrip() throws {
        let id = UUID()
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])
        let decoded = try roundTrip(.photo(triggerID: id, jpeg: jpeg))
        assertEqual(decoded, .photo(triggerID: id, jpeg: jpeg))
    }

    func testAxisChangeRoundTrip() throws {
        for axis in StackAxis.allCases {
            let decoded = try roundTrip(.axisChange(axis))
            assertEqual(decoded, .axisChange(axis))
        }
    }

    func testMalformedJSONRejected() {
        let data = Data("{\"kind\":\"nonsense\"}".utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(PairMessage.self, from: data))
    }

    func testEmptyDataRejected() {
        let data = Data()
        XCTAssertThrowsError(try JSONDecoder().decode(PairMessage.self, from: data))
    }

    func testMissingKindRejected() {
        let data = Data("{\"triggerID\":\"00000000-0000-0000-0000-000000000000\"}".utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(PairMessage.self, from: data))
    }
}
