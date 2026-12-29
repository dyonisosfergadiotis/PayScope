import XCTest
@testable import PayScope

final class PeriodMathTests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)))
    }

    func testRunningYearAveragesCompletedMonthsOnly() throws {
        let now = try date(2026, 4, 10)
        XCTAssertEqual(PeriodMath.averagedMonthCount(forYearOf: now, now: now, calendar: calendar), 3)
    }

    func testJanuaryAveragesItself() throws {
        let now = try date(2026, 1, 10)
        XCTAssertEqual(PeriodMath.averagedMonthCount(forYearOf: now, now: now, calendar: calendar), 1)
    }

    func testOtherYearsAverageAllMonths() throws {
        let now = try date(2026, 4, 10)
        XCTAssertEqual(PeriodMath.averagedMonthCount(forYearOf: try date(2025, 2, 1), now: now, calendar: calendar), 12)
    }

    func testRunningMonthCountsThroughToday() throws {
        let month = DateInterval(start: try date(2026, 4, 1), end: try date(2026, 5, 1))
        let end = PeriodMath.balanceEnd(for: month, now: try date(2026, 4, 10, hour: 15), calendar: calendar)
        XCTAssertEqual(end, try date(2026, 4, 11))
    }

    func testLastDayAndOtherMonthsCountCompletely() throws {
        let month = DateInterval(start: try date(2026, 4, 1), end: try date(2026, 5, 1))
        for now in [try date(2026, 4, 30, hour: 23), try date(2026, 6, 2), try date(2026, 3, 2)] {
            XCTAssertEqual(PeriodMath.balanceEnd(for: month, now: now, calendar: calendar), month.end)
        }
    }
}

final class TimeDigitEntryTests: XCTestCase {
    private func resolve(_ old: String, _ new: String, _ unit: TimeDigitEntry.Unit = .hour) -> TimeDigitEntry.Result {
        TimeDigitEntry.resolve(old: old, new: new, unit: unit)
    }

    func testTwoDigitsCompleteTheField() {
        XCTAssertEqual(resolve("", "1"), .init(text: "1", isComplete: false))
        XCTAssertEqual(resolve("1", "17"), .init(text: "17", isComplete: true))
    }

    func testUnambiguousDigitIsPadded() {
        XCTAssertEqual(resolve("", "9"), .init(text: "09", isComplete: true))
        XCTAssertEqual(resolve("", "5", .minute), .init(text: "5", isComplete: false))
        XCTAssertEqual(resolve("", "6", .minute), .init(text: "06", isComplete: true))
    }

    func testTypingIntoFullFieldStartsOver() {
        XCTAssertEqual(resolve("00", "003", .minute), .init(text: "3", isComplete: false))
        XCTAssertEqual(resolve("08", "087"), .init(text: "07", isComplete: true))
    }

    func testDeletingNeverCompletes() {
        XCTAssertEqual(resolve("09", "0"), .init(text: "0", isComplete: false))
        XCTAssertEqual(resolve("17", "7"), .init(text: "7", isComplete: false))
        XCTAssertEqual(resolve("7", ""), .init(text: "", isComplete: false))
    }
}
