import XCTest
@testable import PayScope

final class CalendarWeekModelTests: XCTestCase {
    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) throws -> Date {
        try XCTUnwrap(Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)))
    }

    private func weeks(_ year: Int, _ month: Int) throws -> [CalendarWeekModel] {
        CalendarWeekModel.weeks(of: try date(year, month, 1)) { CalendarDayModel(date: $0) }
    }

    func testWeeksCoverOnlyTheMonthAndUseISONumbers() throws {
        let december = try weeks(2026, 12)
        XCTAssertEqual(december.map(\.number), [49, 50, 51, 52, 53])
        XCTAssertEqual(december.map(\.days.count), [6, 7, 7, 7, 4])
        XCTAssertEqual(december[2].rangeText(), "14. – 20. Dezember")
        XCTAssertEqual(try weeks(2027, 1).first?.number, 53)
        XCTAssertEqual(try weeks(2026, 2).count, 5)
        XCTAssertEqual(try weeks(2026, 8).count, 6)
    }

    func testEveryDayAppearsOnce() throws {
        for month in 1...12 {
            let days = try weeks(2026, month).flatMap(\.days).map(\.date)
            let count = Calendar.current.range(of: .day, in: .month, for: try date(2026, month, 1))?.count
            XCTAssertEqual(days.count, count)
            XCTAssertEqual(Set(days).count, count)
            XCTAssertEqual(days, days.sorted())
        }
    }

    func testHourRangeContinuesPastMidnight() throws {
        var day = CalendarDayModel(date: try date(2026, 12, 5), type: .work)
        day.start = try date(2026, 12, 5, 22, 30)
        day.end = try date(2026, 12, 6, 6)
        XCTAssertEqual(day.hourRange, 22.5...30)
        XCTAssertFalse(day.isCredited)
    }

    func testTotalsIncludeTipsAndCountOnlyShifts() throws {
        let shift = CalendarDayModel(date: try date(2026, 12, 1), type: .work, paidSeconds: 28_800, payCents: 13_200, tipCents: 500)
        let vacation = CalendarDayModel(date: try date(2026, 12, 2), type: .vacation, paidSeconds: 28_800, payCents: 13_200)
        let tipOnly = CalendarDayModel(date: try date(2026, 12, 3), tipCents: 300)
        let totals = CalendarPeriodTotals(days: [shift, vacation, tipOnly])
        XCTAssertEqual(totals.seconds, 57_600)
        XCTAssertEqual(totals.totalCents, 27_200)
        XCTAssertEqual(totals.tipCents, 800)
        XCTAssertEqual(totals.shiftCount, 1)
    }

    func testTipStoredWithTheShiftIsNotCountedTwice() throws {
        let first = try date(2026, 12, 4)
        let second = try date(2026, 12, 5)
        let third = try date(2026, 12, 6)
        let totals = CalendarPeriodTotals.dailyTips(
            entryAmounts: [first: 2_400, second: 500],
            tipAmounts: [first: 2_400, third: 700]
        )
        XCTAssertEqual(totals, [first: 2_400, second: 500, third: 700])
    }

    func testAgendaMergesConsecutiveCreditedDaysUntilExpanded() throws {
        let days = [
            CalendarDayModel(date: try date(2026, 12, 21), type: .vacation),
            CalendarDayModel(date: try date(2026, 12, 22), type: .vacation),
            CalendarDayModel(date: try date(2026, 12, 23)),
            CalendarDayModel(date: try date(2026, 12, 24), type: .vacation),
            CalendarDayModel(date: try date(2026, 12, 25), type: .holiday)
        ]
        XCTAssertEqual(CalendarAgendaRow.rows(for: days).map(\.days.count), [2, 1, 1, 1])
        XCTAssertEqual(CalendarAgendaRow.rows(for: days, expanded: [days[0].date]).count, 5)
    }

    func testHoursDropMinutesOnlyWhenWhole() {
        XCTAssertEqual(CalendarText.compactHours(28_800), "8")
        XCTAssertEqual(CalendarText.compactHours(24_300), "6:45")
        XCTAssertEqual(CalendarText.hours(28_800), "8:00")
    }

    func testOpenWeekKeepsBarsInsideTheGrid() throws {
        let month = CalendarWeekModel.weeks(of: try date(2026, 12, 1)) { date in
            var day = CalendarDayModel(date: date, type: .work)
            day.start = date.addingTimeInterval(22 * 3600)
            day.end = date.addingTimeInterval(30 * 3600)
            return day
        }
        for size in [CGSize(width: 343, height: 430), CGSize(width: 408, height: 640)] {
            let layout = CalendarWeeksLayout(size: size, weeks: month, selectedWeek: month[1].start)
            XCTAssertEqual(layout.hours, 8...30)
            for day in month[1].days {
                let column = CalendarWeekModel.column(of: day.date)
                let cell = layout.dayFrame(row: 1, column: column)
                let bar = layout.contentFrame(for: day, row: 1).offsetBy(dx: cell.minX, dy: cell.minY)
                XCTAssertTrue(layout.cardFrame(row: 1).contains(bar))
            }
            let closed = CalendarWeeksLayout(size: size, weeks: month, selectedWeek: nil)
            XCTAssertLessThanOrEqual(closed.cardFrame(row: 4).maxY, size.height + 0.5)
        }
    }
}
