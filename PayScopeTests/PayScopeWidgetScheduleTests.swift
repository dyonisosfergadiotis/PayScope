import XCTest
@testable import PayScope

final class PayScopeWidgetScheduleTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 6, day: day, hour: hour, minute: minute)))
    }

    private func shift(_ day: Int, from start: Int, hours: Double) throws -> PayScopeWidgetSchedule.Day {
        let begin = try date(day, start)
        return .init(kind: .shift, day: try date(day), title: "Arbeit", icon: "briefcase.fill", start: begin,
                     end: begin.addingTimeInterval(hours * 3_600), paidSeconds: Int(hours * 3_600), payCents: 10_000)
    }

    private func schedule(_ days: [PayScopeWidgetSchedule.Day], next: Bool = true) -> PayScopeWidgetSchedule {
        .init(accentRawValue: "blue", showsNextShift: next, showsAllDayStatus: true, days: days)
    }

    /// The old snapshot knew one shift and went blank after it.
    func testFollowingShiftsAppearWithoutTheApp() throws {
        let first = try shift(1, from: 8, hours: 8), second = try shift(2, from: 8, hours: 8), third = try shift(3, from: 8, hours: 8)
        let plan = schedule([first, second, third])
        XCTAssertEqual(plan.status(at: try date(1, 7), calendar: calendar), .upcoming(first))
        XCTAssertEqual(plan.status(at: try date(1, 8), calendar: calendar), .active(first))
        XCTAssertEqual(plan.status(at: try date(1, 16), calendar: calendar), .upcoming(second))
        XCTAssertEqual(plan.status(at: try date(2, 17), calendar: calendar), .upcoming(third))
        XCTAssertEqual(plan.status(at: try date(3, 17), calendar: calendar), .empty)
    }

    func testNightShiftStaysActiveOverAnAllDayEntry() throws {
        let night = try shift(1, from: 22, hours: 8)
        let sick = PayScopeWidgetSchedule.Day(kind: .allDay, day: try date(2), title: "Krank", icon: "cross.case.fill",
                                              start: nil, end: nil, paidSeconds: 0, payCents: 0)
        let plan = schedule([night, sick])
        XCTAssertEqual(plan.status(at: try date(2, 3), calendar: calendar), .active(night))
        XCTAssertEqual(plan.payDay(at: try date(2, 3), calendar: calendar), night)
        XCTAssertEqual(plan.status(at: try date(2, 7), calendar: calendar), .allDay(sick))
    }

    func testPayGrowsWithTheShift() throws {
        let day = try shift(1, from: 8, hours: 8)
        XCTAssertEqual(day.earnedCents(at: try date(1, 7)), 0)
        XCTAssertEqual(day.earnedCents(at: try date(1, 12)), 5_000)
        XCTAssertEqual(day.earnedCents(at: try date(1, 20)), 10_000)
    }

    func testTimelineCoversEveryTransitionInOrder() throws {
        let plan = schedule([try shift(1, from: 8, hours: 8), try shift(2, from: 8, hours: 8)])
        let now = try date(1, 7)
        let dates = plan.timelineDates(from: now, calendar: calendar)
        XCTAssertEqual(dates.first, now)
        XCTAssertEqual(dates, dates.sorted())
        XCTAssertEqual(Set(dates).count, dates.count)
        for expected in [try date(1, 8), try date(1, 16), try date(1, 20), try date(2), try date(2, 8), try date(2, 16)] {
            XCTAssertTrue(dates.contains(expected), "\(expected)")
        }
        XCTAssertLessThanOrEqual(dates.count, 90)
    }

    func testHiddenNextShiftKeepsTheRunningOne() throws {
        let day = try shift(1, from: 8, hours: 8)
        let plan = schedule([day], next: false)
        XCTAssertEqual(plan.status(at: try date(1, 7), calendar: calendar), .empty)
        XCTAssertEqual(plan.status(at: try date(1, 9), calendar: calendar), .active(day))
    }

    func testWeekRunsFromMondayToSunday() throws {
        let week = schedule([try shift(3, from: 8, hours: 8)]).week(around: try date(7, 12), calendar: calendar)
        XCTAssertEqual(week.count, 7)
        XCTAssertEqual(week.first?.date, try date(1))
        XCTAssertNotNil(week[2].day)
    }

    func testStoreReportsOnlyRealChanges() throws {
        let suite = "PayScopeWidgetScheduleTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let plan = schedule([try shift(1, from: 8, hours: 8)])
        XCTAssertTrue(PayScopeWidgetStore.save(plan, to: defaults))
        XCTAssertFalse(PayScopeWidgetStore.save(plan, to: defaults))
        XCTAssertEqual(PayScopeWidgetStore.load(from: defaults), plan)
    }
}
