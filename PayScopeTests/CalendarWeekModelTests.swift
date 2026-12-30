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

    func testCountdownCoversOnlyTheRunningAndTheNextShift() throws {
        var day = CalendarDayModel(date: try date(2026, 12, 22), type: .work)
        let start = try date(2026, 12, 22, 9)
        day.start = start
        day.end = try date(2026, 12, 22, 17)

        XCTAssertEqual(day.countdownText(nextShiftStart: start, now: try date(2026, 12, 22, 5, 40)), "in 3:20 h")
        XCTAssertEqual(day.countdownText(nextShiftStart: start, now: try date(2026, 12, 19, 12)), "in 3 Tagen")
        XCTAssertEqual(day.countdownText(nextShiftStart: nil, now: start), "noch 8:00 h")
        XCTAssertEqual(day.countdownText(nextShiftStart: nil, now: try date(2026, 12, 22, 16, 59).addingTimeInterval(30)), "noch 0:01 h")
        XCTAssertNil(day.countdownText(nextShiftStart: nil, now: try date(2026, 12, 22, 17)))
        XCTAssertNil(day.countdownText(nextShiftStart: try date(2026, 12, 21, 9), now: try date(2026, 12, 20)))
    }

    func testProgressStaysBetweenStartAndEnd() throws {
        var day = CalendarDayModel(date: try date(2026, 12, 5), type: .work)
        XCTAssertEqual(day.progress(at: try date(2026, 12, 5)), 0)
        day.start = try date(2026, 12, 5, 22)
        day.end = try date(2026, 12, 6, 6)
        XCTAssertEqual(day.progress(at: try date(2026, 12, 5, 12)), 0)
        XCTAssertEqual(day.progress(at: try date(2026, 12, 6, 2)), 0.5)
        XCTAssertEqual(day.progress(at: try date(2026, 12, 7)), 1)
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

    func testCellShowsTheChosenValue() throws {
        var day = CalendarDayModel(date: try date(2026, 12, 5), type: .work)
        day.start = try date(2026, 12, 5, 13)
        day.end = try date(2026, 12, 5, 21, 30)
        day.paidSeconds = 28_800
        day.presenceSeconds = 30_600
        func text(_ mode: CalendarCellDisplayMode, _ breaks: CalendarHoursBreakMode = .withoutBreak, tips: Bool = false) -> String {
            day.cellContent(displayMode: mode, breakMode: breaks, showsTipsOnly: tips).text
        }
        XCTAssertEqual(text(.hours), "8:00")
        XCTAssertEqual(text(.hours, .withBreak), "8:30")
        XCTAssertEqual(text(.startTime), "13:00")
        XCTAssertEqual(text(.startAndEndTime), "13:00\n21:30")
        XCTAssertEqual(text(.dot), "")
        XCTAssertTrue(day.cellContent(displayMode: .hours, breakMode: .withoutBreak, showsTipsOnly: true).isEmpty)

        // Days without clock times keep their hours in every time mode.
        let vacation = CalendarDayModel(date: try date(2026, 12, 7), type: .vacation, paidSeconds: 27_000)
        XCTAssertEqual(vacation.cellContent(displayMode: .endTime, breakMode: .withoutBreak, showsTipsOnly: false).text, "7:30")
    }

    func testMonthSelectsTodayThenTheFirstEntry() throws {
        var days = try weeks(2026, 12).flatMap(\.days)
        days[3].type = .work
        let today = try date(2026, 12, 17, 9)
        let later = try date(2027, 1, 10)
        XCTAssertEqual(CalendarMonthGrid.defaultDay(in: days, now: today), try date(2026, 12, 17))
        XCTAssertEqual(CalendarMonthGrid.defaultDay(in: days, now: later), try date(2026, 12, 4))
        XCTAssertEqual(CalendarMonthGrid.defaultDay(in: try weeks(2026, 11).flatMap(\.days), now: later), try date(2026, 11, 1))

        let selection = CalendarDaySelectionState()
        selection.day = try date(2026, 12, 24)
        XCTAssertEqual(selection.resolvedDay(in: try date(2026, 12, 1), default: today), try date(2026, 12, 24))
        XCTAssertEqual(selection.resolvedDay(in: try date(2027, 1, 1), default: later), later)
    }
}
