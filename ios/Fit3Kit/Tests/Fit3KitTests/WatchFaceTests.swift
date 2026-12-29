import XCTest
@testable import Fit3Kit

final class WatchFaceTests: XCTestCase {
    /// One list entry: `24, field count, WF_ID, STYLE_ID, CURRENT, NAME`.
    func entry(id: UInt8, style: UInt8, current: Bool, name: String) -> [UInt8] {
        let n = Array(name.utf8)
        return [24, 4, 4, id, 8, style, 11, current ? 1 : 0, 6, UInt8(n.count)] + n
    }

    func list(current: UInt8, maximum: UInt8, _ entries: [[UInt8]]) -> [UInt8] {
        let count = UInt8(entries.count)
        return [0x40, 0, current, 1, maximum, 2, count, 3, count] + entries.flatMap { $0 }
    }

    func testParsesTheInstalledList() throws {
        let m = list(current: 12, maximum: 24, [
            entry(id: 12, style: 0, current: true, name: "wf_name-00012"),
            entry(id: 3, style: 2, current: false, name: "Neon Pulse"),
            entry(id: 0x39, style: 1, current: false, name: "wf_name-01337"),   // 1337 & 0xFF = 0x39
        ])
        let parsed = try XCTUnwrap(BandFace.parseList(m))
        XCTAssertEqual(parsed.maximum, 24)
        XCTAssertEqual(parsed.faces.count, 3)
        XCTAssertEqual(parsed.current?.id, 12)
        XCTAssertEqual(parsed.current?.title, "Face 12")
        XCTAssertEqual(parsed.faces[1].title, "Neon Pulse")
        XCTAssertEqual(parsed.faces[1].style, 2)
        XCTAssertEqual(parsed.faces[2].id, 1337)
        XCTAssertFalse(parsed.faces[2].selectable)
    }

    func testRejectsMalformedLists() {
        // Current flag disagrees with the header's current id.
        XCTAssertNil(BandFace.parseList(list(current: 5, maximum: 24, [entry(id: 12, style: 0, current: true, name: "A")])))
        // The generated name's number does not match the id byte.
        XCTAssertNil(BandFace.parseList(list(current: 12, maximum: 24, [entry(id: 12, style: 0, current: true, name: "wf_name-00013")])))
        // An unknown field: its width is unknown, so the list is refused.
        XCTAssertNil(BandFace.parseList([0x40, 0, 1, 1, 24, 2, 1, 3, 1, 24, 2, 4, 1, 99, 0]))
        // Trailing bytes.
        XCTAssertNil(BandFace.parseList(list(current: 12, maximum: 24, [entry(id: 12, style: 0, current: true, name: "A")]) + [0]))
        // A request, not a response.
        XCTAssertNil(BandFace.parseList([0x00]))
    }

    func testEmptyList() throws {
        let parsed = try XCTUnwrap(BandFace.parseList(list(current: 0, maximum: 24, [])))
        XCTAssertTrue(parsed.faces.isEmpty)
        XCTAssertNil(parsed.current)
    }

    func testRequests() {
        let face = BandFace.Face(id: 7, style: 3, name: nil, current: false)
        XCTAssertEqual(BandFace.listRequest, [0x00])
        XCTAssertEqual(BandFace.selectRequest(face), [0x03, 4, 7, 29, 3])
        XCTAssertEqual(BandFace.deleteRequest(face), [0x05, 4, 7, 29, 3])
        // The current face is never deleted, and faces above 255 cannot be addressed.
        XCTAssertNil(BandFace.deleteRequest(BandFace.Face(id: 7, style: 3, name: nil, current: true)))
        XCTAssertNil(BandFace.selectRequest(BandFace.Face(id: 1337, style: 0, name: nil, current: false)))
    }

    func testResponses() throws {
        let selected = try XCTUnwrap(BandFace.parseSelected([0x43, 4, 7, 29, 3]))
        XCTAssertEqual(selected.wireId, 7)
        XCTAssertEqual(selected.style, 3)
        let current = try XCTUnwrap(BandFace.parseCurrent([0x42, 29, 1, 4, 9]))
        XCTAssertEqual(current.wireId, 9)
        XCTAssertEqual(current.style, 1)
        let deleted = try XCTUnwrap(BandFace.parseDeleted([0x45, 4, 7, 29, 3, 26, 1]))
        XCTAssertTrue(deleted.success)
        XCTAssertNil(BandFace.parseSelected([0x42, 4, 7, 29, 3]))   // wrong message id
        XCTAssertNil(BandFace.parseDeleted([0x45, 4, 7, 29, 3, 26, 2]))
    }
}
