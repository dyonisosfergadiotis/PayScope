import XCTest
@testable import PayScope

final class StatsMonthOverviewTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func shift(_ year: Int, _ month: Int, _ day: Int, hours: Int) -> CalculationInputSnapshot {
        CalculationInputSnapshot(date: date(year, month, day), manualWorkedSeconds: hours * 3600)
    }

    private func overview(
        month: Date,
        now: Date,
        entries: [CalculationInputSnapshot]
    ) -> StatsMonthOverview {
        StatsMonthOverview.make(
            month: month,
            entries: entries,
            settings: CalculationSettingsSnapshot(Settings(payMode: .hourly, hourlyRateCents: 1600)),
            now: now,
            calendar: calendar
        )
    }

    func testRunningMonthComparesThroughToday() {
        let result = overview(
            month: date(2026, 12, 1),
            now: date(2026, 12, 10),
            entries: [
                shift(2026, 12, 2, hours: 8),
                shift(2026, 12, 9, hours: 6),
                shift(2026, 11, 3, hours: 5),
                shift(2026, 11, 20, hours: 8)
            ]
        )

        XCTAssertEqual(result.totalCents, 14 * 1600)
        XCTAssertEqual(result.payPoints.last, .init(day: 10, cents: 14 * 1600))
        XCTAssertEqual(result.previousPayPoints.last, .init(day: 30, cents: 13 * 1600))
        XCTAssertEqual(result.comparison, .init(differenceCents: 9 * 1600, throughDay: 10))
        XCTAssertEqual(result.averageSecondsPerDay, 7 * 3600)
    }

    func testPlannedShiftExtendsLineToMonthTotal() {
        let result = overview(
            month: date(2026, 12, 1),
            now: date(2026, 12, 10),
            entries: [shift(2026, 12, 2, hours: 8), shift(2026, 12, 18, hours: 4)]
        )

        XCTAssertEqual(result.payPoints.last, .init(day: 18, cents: result.totalCents))
        XCTAssertNil(result.comparison)
    }

    func testPastMonthComparesWholeMonthsAcrossYears() {
        let result = overview(
            month: date(2026, 1, 1),
            now: date(2026, 12, 10),
            entries: [shift(2026, 1, 5, hours: 6), shift(2025, 12, 30, hours: 8)]
        )

        XCTAssertEqual(result.payPoints.count, 32)
        XCTAssertEqual(result.comparison, .init(differenceCents: -2 * 1600, throughDay: nil))
    }

    func testRunningLongMonthAfterShortMonth() {
        let result = overview(
            month: date(2026, 3, 1),
            now: date(2026, 3, 30),
            entries: [shift(2026, 3, 2, hours: 8), shift(2026, 2, 27, hours: 5)]
        )

        XCTAssertEqual(result.comparison, .init(differenceCents: 3 * 1600, throughDay: 30))
    }

    func testWeeksRunMondayToSundayAndAddUpToTheMonth() {
        let result = overview(
            month: date(2026, 12, 1),
            now: date(2026, 12, 31),
            entries: [
                shift(2026, 11, 30, hours: 8),
                shift(2026, 12, 6, hours: 3),
                shift(2026, 12, 7, hours: 5),
                shift(2026, 12, 28, hours: 7)
            ]
        )

        XCTAssertEqual(result.weeks.map(\.number), [49, 50, 51, 52, 53])
        XCTAssertEqual(result.weeks.map(\.seconds), [3 * 3600, 5 * 3600, 0, 0, 7 * 3600])
        XCTAssertEqual(result.weeks.reduce(0) { $0 + $1.seconds }, result.totalSeconds)
    }

    func testEarnedPartStopsTodayWhilePlannedDaysStayVisible() {
        let result = overview(
            month: date(2026, 12, 1),
            now: date(2026, 12, 17),
            entries: [
                shift(2026, 12, 16, hours: 6),
                CalculationInputSnapshot(date: date(2026, 12, 18), type: .vacation, creditedOverrideSeconds: 7 * 3600),
                shift(2026, 11, 17, hours: 4),
                shift(2026, 11, 18, hours: 5)
            ]
        )

        XCTAssertEqual(result.earnedThroughDay, 17)
        XCTAssertEqual(result.earnedCents, 6 * 1600)
        XCTAssertEqual(result.totalCents, 13 * 1600)
        XCTAssertEqual(result.comparison, .init(differenceCents: 2 * 1600, throughDay: 17))
        XCTAssertEqual(result.typeTotals.map(\.seconds), [6 * 3600, 7 * 3600])
        XCTAssertEqual(result.typeTotals.map(\.cents), [6 * 1600, 7 * 1600])
        XCTAssertEqual(result.typeTotals.last?.type, .vacation)
        XCTAssertEqual(result.weeks[2].segments.map(\.isPlanned), [false, true])
        XCTAssertEqual(result.weeks[2].firstDay, 14)
        XCTAssertEqual(result.weeks[2].lastDay, 20)
        XCTAssertEqual(result.previousSeconds, 9 * 3600)
        XCTAssertTrue(result.hasPlannedDays)
    }

    func testFutureMonthCountsAsPlanned() {
        let result = overview(
            month: date(2027, 1, 1),
            now: date(2026, 12, 17),
            entries: [shift(2027, 1, 5, hours: 6), shift(2026, 12, 2, hours: 8)]
        )

        XCTAssertEqual(result.earnedThroughDay, 0)
        XCTAssertEqual(result.earnedCents, 0)
        XCTAssertEqual(result.comparison, .init(differenceCents: -2 * 1600, throughDay: nil))
    }
}
