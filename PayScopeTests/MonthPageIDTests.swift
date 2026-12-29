import XCTest
@testable import PayScope

final class MonthPageIDTests: XCTestCase {
    func testRoundTripReturnsStartOfMonth() throws {
        let calendar = Calendar.current
        for month in 1...12 {
            let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: month, day: 17, hour: 13)))
            let id = MonthPageID.id(for: date)
            XCTAssertEqual(MonthPageID.date(for: id), calendar.dateInterval(of: .month, for: date)?.start)
        }
    }

    func testDecemberAndJanuaryAreNeighbours() throws {
        let calendar = Calendar.current
        let december = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31)))
        let january = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1)))
        XCTAssertEqual(MonthPageID.id(for: january) - MonthPageID.id(for: december), 1)
    }
}
