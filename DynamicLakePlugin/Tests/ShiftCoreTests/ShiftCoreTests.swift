import XCTest
@testable import ShiftCore

final class ShiftCoreTests: XCTestCase {
    func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
    func shift(_ id: String, _ start: String, _ end: String) -> Shift {
        Shift(id: id, start: date(start), end: date(end))
    }
    func testExactBoundariesAndAdjacentShifts() {
        let a = shift("a", "2026-11-10T08:00:00Z", "2026-11-10T16:00:00Z")
        let b = shift("b", "2026-11-10T16:00:00Z", "2026-11-10T18:00:00Z")
        XCTAssertFalse(ShiftSelector.select([b,a], now: a.start.addingTimeInterval(-1))!.active)
        XCTAssertTrue(ShiftSelector.select([b,a], now: a.start)!.active)
        XCTAssertEqual(ShiftSelector.select([a,b], now: a.end)!.shift.id, "b")
        XCTAssertNil(ShiftSelector.select([a,b], now: b.end))
    }
    func testSundayNightAndYearBoundary() {
        for (start,end,now) in [
            ("2026-11-08T22:00:00Z", "2026-11-09T06:00:00Z", "2026-11-09T01:00:00Z"),
            ("2026-12-31T22:00:00Z", "2027-01-01T06:00:00Z", "2027-01-01T01:00:00Z")] {
            XCTAssertTrue(ShiftSelector.select([shift("night",start,end)], now: date(now))!.active)
        }
    }
    func testDSTUsesAbsoluteInstants() {
        let spring = shift("spring", "2026-03-29T01:00:00+01:00", "2026-03-29T04:00:00+02:00")
        let fall = shift("fall", "2026-10-25T01:00:00+02:00", "2026-10-25T04:00:00+01:00")
        XCTAssertEqual(spring.end.timeIntervalSince(spring.start), 7200)
        XCTAssertEqual(fall.end.timeIntervalSince(fall.start), 14400)
        XCTAssertTrue(ShiftSelector.select([fall], now: date("2026-10-25T02:30:00+01:00"))!.active)
    }
    func testOverlapAndInvalidIntervals() {
        let a = shift("a", "2026-11-10T08:00:00Z", "2026-11-10T16:00:00Z")
        let b = shift("b", "2026-11-10T09:00:00Z", "2026-11-10T14:00:00Z")
        let invalid = Shift(id: "bad", start: b.end, end: b.start)
        let result = ShiftSelector.select([a,invalid,b], now: date("2026-11-10T10:00:00Z"))!
        XCTAssertEqual(result.shift.id, "b"); XCTAssertTrue(result.overlapping)
        XCTAssertNil(ShiftSelector.select([invalid], now: a.start))
    }
    func export(state: String = "ready", sync: String = "2026-11-10T08:00:00Z", schema: Int = 1) throws -> Export {
        try Export.decode(Data("""
        {"schemaVersion":\(schema),"generation":"test","generatedAt":"2026-11-10T08:00:00Z",
        "lastSuccessfulSyncAt":"\(sync)","syncState":"\(state)",
        "coverageStart":"2026-11-10T08:00:00Z","coverageEnd":"2027-11-10T08:00:00Z",
        "shifts":[{"id":"day","start":"2026-11-10T08:00:00Z","end":"2026-11-10T16:00:00Z"}]}
        """.utf8))
    }
    func testRevocationAndStaleness() throws {
        let now = date("2026-11-10T08:06:00Z")
        XCTAssertTrue(Presentation(export: try export(), now: now).stale)
        XCTAssertFalse(Presentation(export: try export(sync: "2026-11-10T08:05:00Z"), now: now).stale)
        for state in ["signedOut", "disabled"] {
            XCTAssertNil(Presentation(export: try export(state: state), now: now).selection)
        }
        XCTAssertTrue(Presentation(export: try export(state: "offline"), now: now).stale)
        XCTAssertThrowsError(try export(schema: 2))
        XCTAssertThrowsError(try Export.decode(Data("broken".utf8)))
        XCTAssertNil(Presentation(export: nil, now: now).selection)
    }
    func testFragmentedAndCoalescedFrames() throws {
        var decoder = FrameDecoder()
        let frame = Data([0,0,0,2,123,125])
        XCTAssertTrue(try decoder.append(frame.prefix(3)).isEmpty)
        XCTAssertEqual(try decoder.append(Data(frame.dropFirst(3)) + frame), [Data("{}".utf8), Data("{}".utf8)])
        XCTAssertThrowsError(try decoder.append(Data([0,16,0,0])))
    }
}
