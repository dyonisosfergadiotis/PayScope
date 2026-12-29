import XCTest
@testable import PayScope

final class CalculationServiceTests: XCTestCase {
    private let calendar = Calendar.current

    func testStartOfMonthUTCKeepsLocalMonth() {
        let localMonthStart = calendar.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 0, minute: 0))!
        let normalized = localMonthStart.startOfMonthUTC()

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = utc.dateComponents([.year, .month, .day, .hour, .minute], from: normalized)

        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 6)
        XCTAssertEqual(components.day, 1)
        XCTAssertEqual(components.hour, 0)
        XCTAssertEqual(components.minute, 0)
    }

    func testLocalCivilDayAtUTCMidnightDoesNotShiftBerlinDayBackwards() {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let selectedDay = berlin.date(from: DateComponents(year: 2026, month: 9, day: 18))!

        let storedDay = selectedDay.localCivilDayAtUTCMidnight(calendar: berlin)

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = utc.dateComponents([.year, .month, .day, .hour], from: storedDay)
        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 9)
        XCTAssertEqual(components.day, 18)
        XCTAssertEqual(components.hour, 0)
    }

    func testHolidayPreviewUsesSelectedCivilDayForThirteenWeekRule() {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let service = CalculationService(calendar: berlin)
        let settings = Settings(
            vacationLookbackCount: 1,
            countMissingAsZero: false,
            strictHistoryRequired: false,
            holidayCreditingMode: .lookback13Weeks
        )
        let selectedLocalDay = berlin.date(from: DateComponents(year: 2026, month: 9, day: 18))!
        let holiday = DayEntry(
            date: selectedLocalDay.localCivilDayAtUTCMidnight(calendar: berlin),
            type: .holiday
        )
        let correctFridayReference = DayEntry(
            date: berlin.date(byAdding: .day, value: -7, to: selectedLocalDay)!
                .localCivilDayAtUTCMidnight(calendar: berlin),
            type: .work,
            manualWorkedSeconds: 8 * 3600
        )
        let wrongThursdayReference = DayEntry(
            date: berlin.date(byAdding: .day, value: -8, to: selectedLocalDay)!
                .localCivilDayAtUTCMidnight(calendar: berlin),
            type: .work,
            manualWorkedSeconds: 2 * 3600
        )

        let result = service.dayComputation(
            for: holiday,
            allEntries: [holiday, correctFridayReference, wrongThursdayReference],
            settings: settings
        )

        XCTAssertEqual(result.valueSecondsOrZero, 8 * 3600)
    }

    func testSegmentValidation() {
        let now = Date()
        let invalid = TimeSegment(start: now, end: now.addingTimeInterval(3600), breakSeconds: 4000)
        let errors = CalculationService().validateSegments([invalid])
        XCTAssertFalse(errors.isEmpty)
    }

    func testWorkComputationUsesManual() {
        let entry = DayEntry(date: Date(), type: .work, manualWorkedSeconds: 7200)
        let result = CalculationService().workedSeconds(for: entry)
        XCTAssertEqual(try? result.get(), 7200)
    }

    func testWorkedSecondsCacheInvalidatesWhenShiftChangesBeforeSave() {
        let day = dateFrom(year: 2026, month: 5, day: 12)
        let entry = DayEntry(date: day, type: .work)
        entry.shiftStart = day.addingTimeInterval(8 * 3600)
        entry.shiftEnd = day.addingTimeInterval(14 * 3600)
        entry.breakSeconds = 0

        let service = CalculationService()
        XCTAssertEqual(try? service.workedSeconds(for: entry).get(), 6 * 3600)

        entry.shiftEnd = day.addingTimeInterval(15 * 3600)
        XCTAssertEqual(try? service.workedSeconds(for: entry).get(), 6 * 3600 + 30 * 60)
    }

    func testShiftTimeRangeParsesOvernightEndAsNextDay() {
        let range = ShiftTimeRange(startMinute: 22 * 60, endClockMinute: 6 * 60)

        XCTAssertEqual(range?.endMinuteOffset, 30 * 60)
        XCTAssertEqual(range?.durationSeconds, 8 * 3600)
        XCTAssertEqual(range?.crossesMidnight, true)
        XCTAssertEqual(range?.displayRange(), "22:00-06:00 (+1)")
    }

    func testShiftTimeRangeAllowsMidnightEndOnNextDay() {
        let range = ShiftTimeRange(startMinute: 23 * 60 + 30, endClockMinute: 0)

        XCTAssertEqual(range?.endMinuteOffset, 24 * 60)
        XCTAssertEqual(range?.durationSeconds, 30 * 60)
        XCTAssertEqual(range?.crossesMidnight, true)
    }

    func testShiftTimeRangeKeepsMorningShiftSameDay() {
        let range = ShiftTimeRange(startMinute: 0, endClockMinute: 6 * 60)

        XCTAssertEqual(range?.endMinuteOffset, 6 * 60)
        XCTAssertEqual(range?.durationSeconds, 6 * 3600)
        XCTAssertEqual(range?.crossesMidnight, false)
    }

    func testShiftTimeRangeRejectsEqualStartAndEnd() {
        XCTAssertNil(ShiftTimeRange(startMinute: 6 * 60, endClockMinute: 6 * 60))
    }

    func testOvernightShiftStoresAbsoluteEndOnNextDayAndSubtractsPause() {
        let day = dateFrom(year: 2026, month: 5, day: 12)
        let range = ShiftTimeRange(startMinute: 22 * 60, endClockMinute: 6 * 60)
        let entry = DayEntry(date: day, type: .work)
        entry.shiftStart = range?.startDate(on: day)
        entry.shiftEnd = range?.endDate(on: day)
        entry.breakSeconds = 30 * 60

        XCTAssertEqual(Calendar.current.component(.day, from: entry.shiftEnd ?? day), 13)
        XCTAssertEqual(try? CalculationService().workedSeconds(for: entry).get(), 7 * 3600 + 30 * 60)
    }

    func testOvernightShiftCountsInStartMonthAndStaysActiveAfterMidnight() {
        let service = CalculationService()
        let settings = Settings(payMode: .hourly, hourlyRateCents: 2000)
        let day = dateFrom(year: 2026, month: 5, day: 31)
        let range = ShiftTimeRange(startMinute: 22 * 60, endClockMinute: 6 * 60)
        let entry = DayEntry(date: day, type: .work)
        entry.shiftStart = range?.startDate(on: day)
        entry.shiftEnd = range?.endDate(on: day)
        entry.breakSeconds = 30 * 60

        let mayStart = dateFrom(year: 2026, month: 5, day: 1)
        let mayEnd = dateFrom(year: 2026, month: 5, day: 31).addingTimeInterval(24 * 3600 - 1)
        let summary = service.periodSummary(entries: [entry], from: mayStart, to: mayEnd, settings: settings)
        let afterMidnight = dateFrom(year: 2026, month: 6, day: 1).addingTimeInterval(2 * 3600)
        let active = service.activeShiftEntry(at: afterMidnight, entries: [entry])

        XCTAssertEqual(summary.totalSeconds, 7 * 3600 + 30 * 60)
        XCTAssertEqual(active?.shiftStart, entry.shiftStart)
    }

    func testCSVTransferRoundTripsOvernightEndDayOffset() {
        let day = dateFrom(year: 2026, month: 5, day: 12)
        let range = ShiftTimeRange(startMinute: 22 * 60, endClockMinute: 6 * 60)
        let entry = DayEntry(date: day, type: .work)
        entry.shiftStart = range?.startDate(on: day)
        entry.shiftEnd = range?.endDate(on: day)
        entry.breakSeconds = 30 * 60

        let columns = ShiftCSVTransfer.exportColumns(for: entry)
        let csv = """
        categoryIcon,date,start,end,endDayOffset,breakMinutes,type
        briefcase.fill,2026-05-12,22:00,06:00,1,30,work
        """
        let parsed = ShiftCSVTransfer.parse(csv: csv).rows.first

        XCTAssertEqual(columns.endDayOffset, "1")
        XCTAssertEqual(parsed?.endMinuteOffset, 30 * 60)
        XCTAssertEqual(parsed?.breakMinutes, 30)
        XCTAssertEqual(parsed?.hasValidTimeRange, true)
    }

    func testCSVExporterUsesDashesForMissingShiftTimes() {
        let day = dateFrom(year: 2026, month: 5, day: 12)
        let entry = DayEntry(date: day, type: .vacation)

        let csv = CSVExporter().csvForMonth(
            entries: [entry],
            month: day,
            settings: Settings(payMode: .hourly, hourlyRateCents: 2000),
            options: MonthExportOptions(
                includeShiftTimes: true,
                includePay: false,
                includeTips: false,
                includeNotesAndWarnings: true
            )
        )

        let row = csv.split(separator: "\n").dropFirst().first?.split(separator: ",").map(String.init)
        XCTAssertEqual(row?[2], "-")
        XCTAssertEqual(row?[3], "-")
        XCTAssertEqual(row?[4], "-")
        XCTAssertEqual(row?[5], "-")
        XCTAssertEqual(row?.last, "0.00")
    }

    func testCSVExporterCanExcludeSelectedInformation() {
        let day = dateFrom(year: 2026, month: 5, day: 12)
        let range = ShiftTimeRange(startMinute: 8 * 60, endClockMinute: 16 * 60)
        let entry = DayEntry(date: day, type: .work)
        entry.shiftStart = range?.startDate(on: day)
        entry.shiftEnd = range?.endDate(on: day)
        entry.breakSeconds = 30 * 60

        let csv = CSVExporter().csvForMonth(
            entries: [entry],
            tips: [TipEntry(date: day, amountCents: 500)],
            month: day,
            settings: Settings(payMode: .hourly, hourlyRateCents: 2000),
            options: MonthExportOptions(
                includeShiftTimes: false,
                includeBreaks: false,
                includePay: false,
                includeTips: false,
                includeNotesAndWarnings: false
            )
        )

        XCTAssertTrue(csv.hasPrefix("categoryIcon,date,type,workedHours,creditedHours"))
        XCTAssertFalse(csv.contains("08:00"))
        XCTAssertFalse(csv.contains("40.00"))
        XCTAssertFalse(csv.contains("tipAmount"))
        XCTAssertFalse(csv.contains("5.00"))
        XCTAssertFalse(csv.contains("Intern"))
    }

    func testCSVExporterCanIncludeBreaksWithoutShiftTimes() {
        let day = dateFrom(year: 2026, month: 5, day: 12)
        let storedDay = storedDayDateFrom(year: 2026, month: 5, day: 12)
        let range = ShiftTimeRange(startMinute: 8 * 60, endClockMinute: 16 * 60)
        let entry = DayEntry(date: storedDay, type: .work)
        entry.shiftStart = range?.startDate(on: day)
        entry.shiftEnd = range?.endDate(on: day)
        entry.breakSeconds = 30 * 60

        let csv = CSVExporter().csvForMonth(
            entries: [entry],
            month: day,
            settings: Settings(payMode: .hourly, hourlyRateCents: 2000),
            options: MonthExportOptions(
                includeShiftTimes: false,
                includeBreaks: true,
                includePay: false,
                includeTips: false,
                includeNotesAndWarnings: false
            )
        )

        XCTAssertTrue(csv.hasPrefix("categoryIcon,date,breakMinutes,type,workedHours,creditedHours"), csv)
        XCTAssertTrue(csv.contains("briefcase.fill,2026-05-12,30,work"))
        XCTAssertFalse(csv.contains("08:00"))
    }

    func testCSVExporterIncludesTipsAsPlaceholderShiftWithDedicatedTipColumn() {
        let day = dateFrom(year: 2026, month: 5, day: 12)
        let csv = CSVExporter().csvForMonth(
            entries: [],
            tips: [TipEntry(date: day, amountCents: 500)],
            month: day,
            settings: Settings(payMode: .hourly, hourlyRateCents: 2000),
            options: MonthExportOptions(
                includeShiftTimes: false,
                includeBreaks: false,
                includePay: true,
                includeTips: true,
                includeNotesAndWarnings: true
            )
        )

        XCTAssertTrue(csv.hasPrefix("categoryIcon,date,type,workedHours,workedPay,creditedHours,creditedPay,tipAmount"))
        XCTAssertTrue(csv.contains(",2026-05-12,-,-,-,-,-,5.00"))
    }

    func testCSVExporterSkipsTipOnlyDayPlaceholdersWhenTipsAreDisabled() {
        let day = dateFrom(year: 2026, month: 5, day: 12)
        let placeholder = DayEntry(date: day, tipAmountCents: 500)

        let csv = CSVExporter().csvForMonth(
            entries: [placeholder],
            tips: [TipEntry(date: day, amountCents: 500)],
            month: day,
            settings: Settings(payMode: .hourly, hourlyRateCents: 2000),
            options: MonthExportOptions(
                includeShiftTimes: false,
                includeBreaks: false,
                includePay: true,
                includeTips: false,
                includeNotesAndWarnings: true
            )
        )

        let lines = csv.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 1)
        XCTAssertFalse(csv.contains("briefcase.fill"))
        XCTAssertFalse(csv.contains("5.00"))
    }

    func testCSVExporterShowsTipOnlyDaysAsPlaceholderTipRowsWhenTipsAreEnabled() {
        let day = dateFrom(year: 2026, month: 5, day: 12)
        let placeholder = DayEntry(date: day, tipAmountCents: 500)

        let csv = CSVExporter().csvForMonth(
            entries: [placeholder],
            tips: [TipEntry(date: day, amountCents: 500)],
            month: day,
            settings: Settings(payMode: .hourly, hourlyRateCents: 2000),
            options: MonthExportOptions(
                includeShiftTimes: false,
                includeBreaks: false,
                includePay: true,
                includeTips: true,
                includeNotesAndWarnings: true
            )
        )

        let lines = csv.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 2)
        XCTAssertFalse(csv.contains("briefcase.fill,2026-05-12,work,0.00"))
        XCTAssertTrue(csv.contains(",2026-05-12,-,-,-,-,-,5.00"))
    }

    func testCSVExporterCombinesRealShiftAndTipInOneRow() {
        let day = dateFrom(year: 2026, month: 5, day: 12)
        let storedDay = storedDayDateFrom(year: 2026, month: 5, day: 12)
        let range = ShiftTimeRange(startMinute: 8 * 60, endClockMinute: 16 * 60)
        let entry = DayEntry(date: storedDay, type: .work)
        entry.shiftStart = range?.startDate(on: day)
        entry.shiftEnd = range?.endDate(on: day)

        let csv = CSVExporter().csvForMonth(
            entries: [entry],
            tips: [TipEntry(date: day, amountCents: 500)],
            month: day,
            settings: Settings(payMode: .hourly, hourlyRateCents: 2000),
            options: MonthExportOptions(
                includeShiftTimes: false,
                includeBreaks: false,
                includePay: false,
                includeTips: true,
                includeNotesAndWarnings: true
            )
        )

        let lines = csv.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 2, csv)
        XCTAssertTrue(
            lines.contains { $0.hasPrefix("briefcase.fill,2026-05-12,work,") && $0.hasSuffix(",5.00") },
            csv
        )
        XCTAssertFalse(lines.contains(",2026-05-12,-,-,-,5.00"), csv)
    }

    func testCSVExporterKeepsShiftOnlyDayAsSingleShiftRowWhenTipsAreEnabled() {
        let day = dateFrom(year: 2026, month: 5, day: 12)
        let storedDay = storedDayDateFrom(year: 2026, month: 5, day: 12)
        let range = ShiftTimeRange(startMinute: 8 * 60, endClockMinute: 16 * 60)
        let entry = DayEntry(date: storedDay, type: .work)
        entry.shiftStart = range?.startDate(on: day)
        entry.shiftEnd = range?.endDate(on: day)

        let csv = CSVExporter().csvForMonth(
            entries: [entry],
            tips: [],
            month: day,
            settings: Settings(payMode: .hourly, hourlyRateCents: 2000),
            options: MonthExportOptions(
                includeShiftTimes: false,
                includeBreaks: false,
                includePay: false,
                includeTips: true,
                includeNotesAndWarnings: true
            )
        )

        let lines = csv.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 2, csv)
        XCTAssertTrue(lines.contains { $0.hasPrefix("briefcase.fill,2026-05-12,work,") && $0.hasSuffix(",") }, csv)
    }

    func testTextExporterUsesReportTitleAndAtomicShiftFields() {
        let day = dateFrom(year: 2026, month: 5, day: 12)
        let range = ShiftTimeRange(startMinute: 22 * 60, endClockMinute: 6 * 60)
        let entry = DayEntry(date: day, type: .work)
        entry.shiftStart = range?.startDate(on: day)
        entry.shiftEnd = range?.endDate(on: day)
        entry.breakSeconds = 30 * 60

        let text = ShiftTextExporter().textForMonth(
            entries: [entry],
            tips: [],
            month: day,
            settings: Settings(payMode: .hourly, hourlyRateCents: 2000),
            options: MonthExportOptions(
                includeShiftTimes: true,
                includePay: false,
                includeTips: false,
                includeNotesAndWarnings: true
            )
        )

        XCTAssertTrue(text.hasPrefix("Mai 2026\nMonatsreport"))
        XCTAssertTrue(text.contains("Start 22:00 | Ende 06:00 (+1) | Pause 30 min"))
        XCTAssertFalse(text.contains("Notiz:"))
    }

    func testTextExporterCanExcludeSelectedInformation() {
        let day = dateFrom(year: 2026, month: 5, day: 12)
        let range = ShiftTimeRange(startMinute: 8 * 60, endClockMinute: 16 * 60)
        let entry = DayEntry(date: day, type: .work)
        entry.shiftStart = range?.startDate(on: day)
        entry.shiftEnd = range?.endDate(on: day)
        entry.breakSeconds = 30 * 60

        let text = ShiftTextExporter().textForMonth(
            entries: [entry],
            tips: [TipEntry(date: day, amountCents: 500)],
            month: day,
            settings: Settings(payMode: .hourly, hourlyRateCents: 2000),
            options: MonthExportOptions(
                includeShiftTimes: false,
                includeBreaks: false,
                includePay: false,
                includeTips: false,
                includeNotesAndWarnings: false
            )
        )

        XCTAssertTrue(text.contains("Stunden:"))
        XCTAssertFalse(text.contains("08:00"))
        XCTAssertFalse(text.contains("Pause"))
        XCTAssertFalse(text.contains("Lohn"))
        XCTAssertFalse(text.contains("Trinkgeld"))
        XCTAssertFalse(text.contains("Intern"))
    }

    func testTextExporterCanIncludeBreaksWithoutShiftTimes() {
        let day = dateFrom(year: 2026, month: 5, day: 12)
        let range = ShiftTimeRange(startMinute: 8 * 60, endClockMinute: 16 * 60)
        let entry = DayEntry(date: day, type: .work)
        entry.shiftStart = range?.startDate(on: day)
        entry.shiftEnd = range?.endDate(on: day)
        entry.breakSeconds = 30 * 60

        let text = ShiftTextExporter().textForMonth(
            entries: [entry],
            tips: [],
            month: day,
            settings: Settings(payMode: .hourly, hourlyRateCents: 2000),
            options: MonthExportOptions(
                includeShiftTimes: false,
                includeBreaks: true,
                includePay: false,
                includeTips: false,
                includeNotesAndWarnings: false
            )
        )

        XCTAssertTrue(text.contains("Pause 30 min"))
        XCTAssertFalse(text.contains("Start 08:00"))
    }

    func testTextExporterIncludesTipsAsPlaceholderShiftRow() {
        let day = dateFrom(year: 2026, month: 5, day: 12)

        let text = ShiftTextExporter().textForMonth(
            entries: [],
            tips: [TipEntry(date: day, amountCents: 500)],
            month: day,
            settings: Settings(payMode: .hourly, hourlyRateCents: 2000),
            options: MonthExportOptions(
                includeShiftTimes: true,
                includePay: true,
                includeTips: true,
                includeNotesAndWarnings: true
            )
        )

        XCTAssertTrue(text.contains("12.05.2026 | - | Start - | Ende - | Pause - | Stunden - | Lohn - | Trinkgeld"))
        XCTAssertTrue(text.contains("5"))
    }

    func testTextExporterCombinesRealShiftAndTipInOneRow() {
        let day = dateFrom(year: 2026, month: 5, day: 12)
        let storedDay = storedDayDateFrom(year: 2026, month: 5, day: 12)
        let range = ShiftTimeRange(startMinute: 8 * 60, endClockMinute: 16 * 60)
        let entry = DayEntry(date: storedDay, type: .work)
        entry.shiftStart = range?.startDate(on: day)
        entry.shiftEnd = range?.endDate(on: day)

        let text = ShiftTextExporter().textForMonth(
            entries: [entry],
            tips: [TipEntry(date: day, amountCents: 500)],
            month: day,
            settings: Settings(payMode: .hourly, hourlyRateCents: 2000),
            options: MonthExportOptions(
                includeShiftTimes: true,
                includePay: false,
                includeTips: true,
                includeNotesAndWarnings: true
            )
        )

        let shiftLine = text
            .split(separator: "\n")
            .map(String.init)
            .first { $0.contains("Arbeit") }
        XCTAssertTrue(shiftLine?.contains("Trinkgeld") == true, text)
        XCTAssertFalse(text.contains("12.05.2026 | - | Start - | Ende -"), text)
    }

    func testTextExporterSkipsTipOnlyDayPlaceholders() {
        let day = dateFrom(year: 2026, month: 5, day: 12)
        let placeholder = DayEntry(date: day, tipAmountCents: 500)

        let text = ShiftTextExporter().textForMonth(
            entries: [placeholder],
            tips: [TipEntry(date: day, amountCents: 500)],
            month: day,
            settings: Settings(payMode: .hourly, hourlyRateCents: 2000),
            options: MonthExportOptions(
                includeShiftTimes: true,
                includePay: true,
                includeTips: true,
                includeNotesAndWarnings: true
            )
        )

        XCTAssertFalse(text.contains("Arbeit | Start - | Ende -"))
        XCTAssertFalse(text.contains("Keine Schichten."))
        XCTAssertTrue(text.contains("Trinkgeld"))
        XCTAssertTrue(text.contains("5"))
    }

    func testTipOnlyPlaceholderIsNotARealTrackedDayAndDoesNotAffectSummary() {
        let day = dateFrom(year: 2026, month: 5, day: 12)
        let placeholder = DayEntry(date: day, tipAmountCents: 500)
        let settings = Settings(payMode: .hourly, hourlyRateCents: 2000)
        let service = CalculationService()
        let summary = service.periodSummary(entries: [placeholder], from: day, to: day.addingTimeInterval(86399), settings: settings)
        let lookup = service.makeEntriesByDateLookup(from: [placeholder])

        XCTAssertTrue(placeholder.isTipOnlyPlaceholder)
        XCTAssertFalse(placeholder.isRealTrackedDay)
        XCTAssertEqual(summary.totalSeconds, 0)
        XCTAssertTrue(lookup.isEmpty)
    }

    func testPDFExporterHandlesTipOnlyRowsWithoutDummyShift() throws {
        let day = dateFrom(year: 2026, month: 5, day: 12)
        let placeholder = DayEntry(date: day, tipAmountCents: 500)
        let url = try ShiftPDFExporter().pdfURLForMonth(
            entries: [placeholder],
            tips: [TipEntry(date: day, amountCents: 500)],
            month: day,
            settings: Settings(payMode: .hourly, hourlyRateCents: 2000),
            options: MonthExportOptions(
                includeShiftTimes: true,
                includeBreaks: true,
                includePay: true,
                includeTips: true,
                includeNotesAndWarnings: true
            )
        )

        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertGreaterThan((try Data(contentsOf: url)).count, 0)
    }

    func testSettingCanDisableBreakCalculation() {
        let day = dateFrom(year: 2026, month: 5, day: 12)
        let entry = DayEntry(date: day, type: .work)
        entry.shiftStart = day.addingTimeInterval(8 * 3600)
        entry.shiftEnd = day.addingTimeInterval(16 * 3600)
        entry.breakSeconds = 30 * 60

        let settings = Settings(payMode: .hourly, hourlyRateCents: 2000, calculateBreaks: false)
        let result = CalculationService().dayComputation(for: entry, allEntries: [entry], settings: settings)

        XCTAssertEqual(result.valueSecondsOrZero, 8 * 3600)
        XCTAssertEqual(result.valueCentsOrZero, 16000)
    }

    func testDayComputationCacheInvalidatesWhenSettingsChangeBeforeSave() {
        let day = dateFrom(year: 2026, month: 5, day: 12)
        let entry = DayEntry(date: day, type: .work)
        entry.shiftStart = day.addingTimeInterval(8 * 3600)
        entry.shiftEnd = day.addingTimeInterval(16 * 3600)
        entry.breakSeconds = 30 * 60

        let settings = Settings(payMode: .hourly, hourlyRateCents: 2000, calculateBreaks: true)
        let service = CalculationService()

        XCTAssertEqual(service.dayComputation(for: entry, allEntries: [entry], settings: settings).valueSecondsOrZero, 7 * 3600 + 30 * 60)

        settings.calculateBreaks = false
        XCTAssertEqual(service.dayComputation(for: entry, allEntries: [entry], settings: settings).valueSecondsOrZero, 8 * 3600)
    }

    func testDisablingBreakCalculationSkipsLegalMinimumBreaks() {
        let day = dateFrom(year: 2026, month: 5, day: 12)
        let entry = DayEntry(date: day, type: .work)
        entry.shiftStart = day
        entry.shiftEnd = day.addingTimeInterval(7 * 3600)
        entry.breakSeconds = 0

        let settings = Settings(calculateBreaks: false)
        let result = CalculationService().dayComputation(for: entry, allEntries: [entry], settings: settings)

        XCTAssertEqual(result.valueSecondsOrZero, 7 * 3600)
    }

    func testLegalBreakToleranceCorrectionAtSixHoursWindow() {
        let entry = DayEntry(date: Date(), type: .work, manualWorkedSeconds: 6 * 3600 + 10 * 60)
        let result = CalculationService().workedSeconds(for: entry)
        XCTAssertEqual(try? result.get(), 6 * 3600)
    }

    func testLegalBreakToleranceCorrectionDoesNotApplyToManualType() {
        let entry = DayEntry(date: Date(), type: .manual, manualWorkedSeconds: 6 * 3600 + 10 * 60)
        let result = CalculationService().workedSeconds(for: entry)
        XCTAssertEqual(try? result.get(), 6 * 3600 + 10 * 60)
    }

    func testCalendarHoursUsesCurrentComputationForCreditedDayInWithBreakMode() {
        let cachedAutoCredit = 3 * 3600 + 13 * 60
        let currentCredit = 5 * 3600 + 42 * 60
        let entry = DayEntry(date: Date(), type: .sick, manualWorkedSeconds: cachedAutoCredit)

        let displayed = CalculationService().calendarHoursSeconds(
            for: entry,
            computedSeconds: currentCredit,
            breakMode: .withBreak
        )

        XCTAssertEqual(displayed, currentCredit)
    }

    func testExistingSickDayUsesSavedAutoCreditedSnapshot() {
        let targetDate = dateFrom(year: 2026, month: 9, day: 18)
        let savedCredit = 3 * 3600 + 13 * 60
        let sickDay = DayEntry(
            date: targetDate,
            type: .sick,
            manualWorkedSeconds: savedCredit
        )
        let reference = DayEntry(
            date: targetDate.addingDays(-7, calendar: calendar),
            type: .work,
            manualWorkedSeconds: 6 * 3600
        )
        let settings = Settings(vacationLookbackCount: 1)

        let result = CalculationService(calendar: calendar).dayComputation(
            for: sickDay,
            allEntries: [sickDay, reference],
            settings: settings
        )

        XCTAssertEqual(result.valueSecondsOrZero, savedCredit)
    }

    func testLookbackAverageUsesTwelveOrThirteenWeeks() {
        let targetDate = dateFrom(year: 2026, month: 9, day: 18)
        let sickDay = DayEntry(date: targetDate, type: .sick)
        // Week 13 is empty and therefore counts as 0 only for the 13-week rule.
        let references = (1...12).map { week in
            DayEntry(
                date: targetDate.addingDays(week * -7, calendar: calendar),
                type: .manual,
                manualWorkedSeconds: 13 * 1800
            )
        }
        let service = CalculationService(calendar: calendar)
        let entriesByDate = service.makeEntriesByDateLookup(from: [sickDay] + references)

        let twelve = service.creditedResult(
            for: sickDay, entriesByDate: entriesByDate, settings: Settings(vacationLookbackCount: 12)
        )
        let thirteen = service.creditedResult(
            for: sickDay, entriesByDate: entriesByDate, settings: Settings(vacationLookbackCount: 13)
        )

        XCTAssertEqual(twelve.valueSecondsOrZero, 13 * 1800)
        XCTAssertEqual(thirteen.valueSecondsOrZero, 12 * 1800)
    }

    func testExplicitCreditedRefreshIgnoresTargetsSavedSnapshot() {
        let targetDate = dateFrom(year: 2026, month: 9, day: 18)
        let sickDay = DayEntry(
            date: targetDate,
            type: .sick,
            manualWorkedSeconds: 3 * 3600 + 13 * 60
        )
        let reference = DayEntry(
            date: targetDate.addingDays(-7, calendar: calendar),
            type: .work,
            manualWorkedSeconds: 6 * 3600
        )
        let settings = Settings(vacationLookbackCount: 1)
        let service = CalculationService(calendar: calendar)

        let result = service.creditedResult(
            for: sickDay,
            entriesByDate: service.makeEntriesByDateLookup(from: [sickDay, reference]),
            settings: settings
        )

        XCTAssertEqual(result.valueSecondsOrZero, 6 * 3600)
    }

    func testCalendarHoursWithBreakUsesGrossDurationForWorkShift() {
        let start = dateFrom(year: 2026, month: 9, day: 18)
        let entry = DayEntry(date: start, type: .work)
        entry.shiftStart = start
        entry.shiftEnd = start.addingTimeInterval(6 * 3600)
        entry.breakSeconds = 30 * 60

        let displayed = CalculationService().calendarHoursSeconds(
            for: entry,
            computedSeconds: 5 * 3600 + 30 * 60,
            breakMode: .withBreak
        )

        XCTAssertEqual(displayed, 6 * 3600)
    }

    func testCalendarHoursWithoutBreakUsesComputedNetDurationForWorkShift() {
        let start = dateFrom(year: 2026, month: 9, day: 18)
        let entry = DayEntry(date: start, type: .work)
        entry.shiftStart = start
        entry.shiftEnd = start.addingTimeInterval(6 * 3600)
        entry.breakSeconds = 30 * 60

        let netSeconds = 5 * 3600 + 30 * 60
        let displayed = CalculationService().calendarHoursSeconds(
            for: entry,
            computedSeconds: netSeconds,
            breakMode: .withoutBreak
        )

        XCTAssertEqual(displayed, netSeconds)
    }

    func testLegalBreakToleranceCorrectionAtNineHoursWindow() {
        let entry = DayEntry(date: Date(), type: .work, manualWorkedSeconds: 9 * 3600 + 12 * 60)
        let result = CalculationService().workedSeconds(for: entry)
        XCTAssertEqual(try? result.get(), 9 * 3600)
    }

    func testLegalBreakToleranceCorrectionAtSixHoursEdgeFifteenMinutes() {
        let entry = DayEntry(date: Date(), type: .work, manualWorkedSeconds: 6 * 3600 + 15 * 60)
        let result = CalculationService().workedSeconds(for: entry)
        XCTAssertEqual(try? result.get(), 6 * 3600)
    }

    func testNoMandatoryBreakAppliedAtSixHoursFifteenMinutesWithoutExplicitBreak() {
        let start = dateFrom(year: 2026, month: 2, day: 17)
        let end = start.addingTimeInterval(6 * 3600 + 15 * 60)
        let segment = TimeSegment(start: start, end: end, breakSeconds: 0)
        let entry = DayEntry(date: start, type: .work, segments: [segment])

        let result = CalculationService().workedSeconds(for: entry)
        XCTAssertEqual(try? result.get(), 6 * 3600)
    }

    func testNoToleranceCorrectionOutsideWindow() {
        let entry = DayEntry(date: Date(), type: .work, manualWorkedSeconds: 6 * 3600 + 20 * 60)
        let result = CalculationService().workedSeconds(for: entry)
        XCTAssertEqual(try? result.get(), 6 * 3600 + 20 * 60)
    }

    func testUnderSixHoursWithBreakOnlySubtractsEnteredBreak() {
        let start = dateFrom(year: 2026, month: 2, day: 17)
        let end = start.addingTimeInterval(5 * 3600 + 50 * 60)
        let segment = TimeSegment(start: start, end: end, breakSeconds: 10 * 60)
        let entry = DayEntry(date: start, type: .work, segments: [segment])

        let result = CalculationService().workedSeconds(for: entry)
        XCTAssertEqual(try? result.get(), 5 * 3600 + 40 * 60)
    }

    func testOverSixHoursWithTooLittleBreakSubtractsComplementToThirtyMinutes() {
        let start = dateFrom(year: 2026, month: 2, day: 17)
        let end = start.addingTimeInterval(7 * 3600)
        let segment = TimeSegment(start: start, end: end, breakSeconds: 10 * 60)
        let entry = DayEntry(date: start, type: .work, segments: [segment])

        let result = CalculationService().workedSeconds(for: entry)
        XCTAssertEqual(try? result.get(), 6 * 3600 + 30 * 60)
    }

    func testOverNineHoursWithTooLittleBreakSubtractsComplementToFortyFiveMinutes() {
        let start = dateFrom(year: 2026, month: 2, day: 17)
        let end = start.addingTimeInterval(10 * 3600)
        let segment = TimeSegment(start: start, end: end, breakSeconds: 30 * 60)
        let entry = DayEntry(date: start, type: .work, segments: [segment])

        let result = CalculationService().workedSeconds(for: entry)
        XCTAssertEqual(try? result.get(), 9 * 3600)
    }

    func testNineHoursWithoutExplicitBreakOnlyAppliesThirtyMinutes() {
        let start = dateFrom(year: 2026, month: 2, day: 17)
        let end = start.addingTimeInterval(9 * 3600)
        let segment = TimeSegment(start: start, end: end, breakSeconds: 0)
        let entry = DayEntry(date: start, type: .work, segments: [segment])

        let result = CalculationService().workedSeconds(for: entry)
        XCTAssertEqual(try? result.get(), 8 * 3600 + 30 * 60)
    }

    func testLookbackSufficientHistoryOK() {
        let settings = Settings(hasCompletedOnboarding: true, payMode: .hourly, hourlyRateCents: 2000, strictHistoryRequired: true)
        let targetDate = dateFrom(year: 2026, month: 5, day: 20)
        let target = DayEntry(date: targetDate, type: .vacation)
        var entries: [DayEntry] = [target]

        for i in 1...13 {
            let refDate = targetDate.addingDays(i * -7, calendar: calendar)
            entries.append(DayEntry(date: refDate, type: .work, manualWorkedSeconds: 28800))
        }

        let service = CalculationService()
        let result = service.creditedResult(for: target, entriesByDate: service.makeEntriesByDateLookup(from: entries), settings: settings)
        if case let .ok(valueSeconds, _) = result {
            XCTAssertEqual(valueSeconds, 28800)
        } else {
            XCTFail("Expected ok")
        }
    }

    func testLookbackCacheInvalidatesWhenReferenceEntryChangesBeforeSave() {
        let settings = Settings(
            payMode: .hourly,
            hourlyRateCents: 2000,
            vacationLookbackCount: 1,
            countMissingAsZero: false,
            strictHistoryRequired: false
        )
        let targetDate = dateFrom(year: 2026, month: 5, day: 20)
        let target = DayEntry(date: targetDate, type: .vacation)
        let reference = DayEntry(
            date: targetDate.addingDays(-7, calendar: calendar),
            type: .work,
            manualWorkedSeconds: 6 * 3600
        )
        let service = CalculationService()

        XCTAssertEqual(service.dayComputation(for: target, allEntries: [target, reference], settings: settings).valueSecondsOrZero, 6 * 3600)

        reference.manualWorkedSeconds = 8 * 3600
        XCTAssertEqual(service.dayComputation(for: target, allEntries: [target, reference], settings: settings).valueSecondsOrZero, 8 * 3600)
    }

    func testLookbackInsufficientHistoryReturnsZeroWarning() {
        let settings = Settings(hasCompletedOnboarding: true, strictHistoryRequired: true)
        let target = DayEntry(date: date(daysBack: 0), type: .sick)
        let service = CalculationService()
        let result = service.creditedResult(for: target, entriesByDate: service.makeEntriesByDateLookup(from: [target]), settings: settings)
        if case let .warning(valueSeconds, _, _) = result {
            XCTAssertEqual(valueSeconds, 0)
        } else {
            XCTFail("Expected warning with zero value")
        }
    }

    func testMissingEntriesAlwaysCountAsZero() {
        let target = DayEntry(date: date(daysBack: 0), type: .vacation)

        let service = CalculationService()
        let strictOffZeroOff = Settings(countMissingAsZero: false, strictHistoryRequired: false)
        let r1 = service.creditedResult(for: target, entriesByDate: service.makeEntriesByDateLookup(from: [target]), settings: strictOffZeroOff)
        if case .error = r1 {} else { XCTFail("Expected missing history error") }

        let strictOffZeroOn = Settings(countMissingAsZero: true, strictHistoryRequired: false)
        let r2 = service.creditedResult(for: target, entriesByDate: service.makeEntriesByDateLookup(from: [target]), settings: strictOffZeroOn)
        if case .warning = r2 {} else { XCTFail("Expected warning") }
    }

    func testAllZerosTriggersWarning() {
        let settings = Settings(strictHistoryRequired: true)
        let target = DayEntry(date: date(daysBack: 0), type: .vacation)
        var entries: [DayEntry] = [target]
        for i in 1...13 {
            entries.append(DayEntry(date: date(daysBack: i * 7), type: .work))
        }
        let service = CalculationService()
        let result = service.creditedResult(for: target, entriesByDate: service.makeEntriesByDateLookup(from: entries), settings: settings)
        if case let .warning(valueSeconds, _, _) = result {
            XCTAssertEqual(valueSeconds, 0)
        } else {
            XCTFail("Expected warning")
        }
    }

    func testWeekGroupingStartsOnMonday() {
        let service = CalculationService()
        let date = dateFrom(year: 2026, month: 2, day: 18)
        let mondayStart = service.weekStartDate(for: date)
        XCTAssertEqual(mondayStart, dateFrom(year: 2026, month: 2, day: 16))
    }

    func testEarnedSecondsSoFarCountsRunningShiftOnlyUntilNow() {
        let service = CalculationService(calendar: calendar)
        let settings = Settings(payMode: .hourly, hourlyRateCents: 2000)
        let day = dateFrom(year: 2026, month: 5, day: 14)
        let entry = DayEntry(date: day, type: .work)
        entry.shiftStart = dateTimeFrom(year: 2026, month: 5, day: 14, hour: 8)
        entry.shiftEnd = dateTimeFrom(year: 2026, month: 5, day: 14, hour: 16)
        entry.breakSeconds = 3600

        let entriesByDate = service.makeEntriesByDateLookup(from: [entry])
        let seconds = service.earnedSecondsSoFar(
            for: entry,
            asOf: dateTimeFrom(year: 2026, month: 5, day: 14, hour: 12),
            entriesByDate: entriesByDate,
            settings: settings
        )

        XCTAssertEqual(seconds, 3 * 3600 + 30 * 60)
    }

    func testTodayEarnedSecondsDoesNotCountUpcomingShift() {
        let service = CalculationService(calendar: calendar)
        let settings = Settings(payMode: .hourly, hourlyRateCents: 2000)
        let day = storedDayDateFrom(year: 2026, month: 5, day: 14)
        let entry = DayEntry(date: day, type: .work)
        entry.shiftStart = dateTimeFrom(year: 2026, month: 5, day: 14, hour: 14)
        entry.shiftEnd = dateTimeFrom(year: 2026, month: 5, day: 14, hour: 18)
        entry.breakSeconds = 0

        let now = dateTimeFrom(year: 2026, month: 5, day: 14, hour: 10)

        XCTAssertEqual(service.todayEarnedSecondsSoFar(entries: [entry], asOf: now, settings: settings), 0)
        XCTAssertEqual(service.weekEarnedSecondsSoFar(entries: [entry], asOf: now, settings: settings), 0)
    }

    func testEarnedSecondsSoFarUsesCompletedDayCalculationAfterShiftEnd() {
        let service = CalculationService(calendar: calendar)
        let settings = Settings(payMode: .hourly, hourlyRateCents: 2000)
        let day = storedDayDateFrom(year: 2026, month: 5, day: 14)
        let entry = DayEntry(date: day, type: .work)
        entry.shiftStart = dateTimeFrom(year: 2026, month: 5, day: 14, hour: 8)
        entry.shiftEnd = dateTimeFrom(year: 2026, month: 5, day: 14, hour: 14, minute: 10)
        entry.breakSeconds = 0

        let now = dateTimeFrom(year: 2026, month: 5, day: 14, hour: 15)

        XCTAssertEqual(service.todayEarnedSecondsSoFar(entries: [entry], asOf: now, settings: settings), 6 * 3600)
        XCTAssertEqual(service.weekEarnedSecondsSoFar(entries: [entry], asOf: now, settings: settings), 6 * 3600)
    }

    func testWeekEarnedSecondsUsesPreviousWeekdaysPlusTodaySoFar() {
        let service = CalculationService(calendar: calendar)
        let settings = Settings(payMode: .hourly, hourlyRateCents: 2000)
        let monday = DayEntry(date: storedDayDateFrom(year: 2026, month: 5, day: 11), type: .work, manualWorkedSeconds: 2 * 3600)
        let wednesday = DayEntry(date: storedDayDateFrom(year: 2026, month: 5, day: 13), type: .work, manualWorkedSeconds: 3 * 3600)
        let today = DayEntry(date: storedDayDateFrom(year: 2026, month: 5, day: 14), type: .work)
        today.shiftStart = dateTimeFrom(year: 2026, month: 5, day: 14, hour: 8)
        today.shiftEnd = dateTimeFrom(year: 2026, month: 5, day: 14, hour: 16)
        today.breakSeconds = 0

        let now = dateTimeFrom(year: 2026, month: 5, day: 14, hour: 10)
        let seconds = service.weekEarnedSecondsSoFar(
            entries: [monday, wednesday, today],
            asOf: now,
            settings: settings
        )

        XCTAssertEqual(seconds, 7 * 3600)
    }

    func testWeekEarnedSecondsUsesRunningPreviousDayOnlySoFar() {
        let service = CalculationService(calendar: calendar)
        let settings = Settings(payMode: .hourly, hourlyRateCents: 2000)
        let monday = storedDayDateFrom(year: 2026, month: 5, day: 11)
        let entry = DayEntry(date: monday, type: .work)
        entry.shiftStart = dateTimeFrom(year: 2026, month: 5, day: 11, hour: 22)
        entry.shiftEnd = dateTimeFrom(year: 2026, month: 5, day: 12, hour: 6)
        entry.breakSeconds = 30 * 60

        let now = dateTimeFrom(year: 2026, month: 5, day: 12, hour: 2)
        let seconds = service.weekEarnedSecondsSoFar(
            entries: [entry],
            asOf: now,
            settings: settings
        )

        XCTAssertEqual(seconds, 3 * 3600 + 45 * 60)
    }

    func testHolidayCreditMode() {
        let service = CalculationService()
        let zero = Settings(weeklyTargetSeconds: 180000, holidayCreditingMode: .zero)
        XCTAssertEqual(service.holidayCreditedSeconds(settings: zero), 0)

        let distributed = Settings(weeklyTargetSeconds: 180000, holidayCreditingMode: .weeklyTargetDistributed, scheduledWorkdaysCount: 5)
        XCTAssertEqual(service.holidayCreditedSeconds(settings: distributed), 36000)
    }

    func testHolidayFixedValueFallsBackToZeroWhenUnsetAndNoWeeklyTarget() {
        let settings = Settings(
            weeklyTargetSeconds: nil,
            holidayCreditingMode: .fixedValue,
            holidayFixedSeconds: nil
        )
        let holiday = DayEntry(date: date(daysBack: 0), type: .holiday)
        let result = CalculationService().dayComputation(for: holiday, allEntries: [holiday], settings: settings)

        if case let .ok(valueSeconds, _) = result {
            XCTAssertEqual(valueSeconds, 0)
        } else {
            XCTFail("Expected zero when no fixed holiday value or weekly target is set.")
        }
    }

    func testHolidayUsesThirteenWeekRuleInStrictMode() {
        let settings = Settings(strictHistoryRequired: true, holidayCreditingMode: .lookback13Weeks)
        let holiday = DayEntry(date: date(daysBack: 0), type: .holiday)
        let result = CalculationService().dayComputation(for: holiday, allEntries: [holiday], settings: settings)

        if case let .warning(valueSeconds, _, _) = result {
            XCTAssertEqual(valueSeconds, 0)
        } else {
            XCTFail("Expected warning because missing history is counted as zero.")
        }
    }

    func testExportComputationUsesStoredCreditedHolidayValue() {
        let settings = Settings(
            payMode: .hourly,
            hourlyRateCents: 2000,
            countMissingAsZero: false,
            strictHistoryRequired: true,
            holidayCreditingMode: .lookback13Weeks
        )
        let holiday = DayEntry(
            date: date(daysBack: 0),
            type: .holiday,
            manualWorkedSeconds: 8 * 3600
        )
        let result = CalculationService().exportComputation(for: holiday, allEntries: [holiday], settings: settings)

        if case let .ok(valueSeconds, valueCents) = result {
            XCTAssertEqual(valueSeconds, 8 * 3600)
            XCTAssertEqual(valueCents, 16000)
        } else {
            XCTFail("Expected export to use the saved credited value.")
        }
    }

    func testMissingWeeksAreIncludedAsZeroInAverage() {
        let settings = Settings(strictHistoryRequired: true)
        let target = DayEntry(date: date(daysBack: 0), type: .vacation)
        let oneReference = DayEntry(date: date(daysBack: 7), type: .work, manualWorkedSeconds: 13000)
        let service = CalculationService()
        let result = service.creditedResult(
            for: target,
            entriesByDate: service.makeEntriesByDateLookup(from: [target, oneReference]),
            settings: settings
        )

        if case let .ok(valueSeconds, _) = result {
            XCTAssertEqual(valueSeconds, 1020)
        } else {
            XCTFail("Expected ok with averaged value including missing weeks as zero.")
        }
    }

    func testVacationCanUseFixedValueMode() {
        let settings = Settings(
            payMode: .hourly,
            hourlyRateCents: 2000,
            vacationCreditingMode: .fixedValue,
            vacationFixedSeconds: 7 * 3600 + 30 * 60
        )
        let vacation = DayEntry(date: date(daysBack: 0), type: .vacation)
        let result = CalculationService().dayComputation(for: vacation, allEntries: [vacation], settings: settings)

        if case let .ok(valueSeconds, valueCents) = result {
            XCTAssertEqual(valueSeconds, 7 * 3600 + 30 * 60)
            XCTAssertEqual(valueCents, 15000)
        } else {
            XCTFail("Expected fixed vacation value to be used.")
        }
    }

    func testVacationFixedValueFallsBackToZeroWhenUnset() {
        let settings = Settings(vacationCreditingMode: .fixedValue, vacationFixedSeconds: nil)
        let vacation = DayEntry(date: date(daysBack: 0), type: .vacation)
        let result = CalculationService().dayComputation(for: vacation, allEntries: [vacation], settings: settings)

        if case let .ok(valueSeconds, _) = result {
            XCTAssertEqual(valueSeconds, 0)
        } else {
            XCTFail("Expected zero when no fixed vacation value is set.")
        }
    }

    func testVacationOverrideTakesPrecedenceOverFixedValue() {
        let settings = Settings(vacationCreditingMode: .fixedValue, vacationFixedSeconds: 8 * 3600)
        let vacation = DayEntry(
            date: date(daysBack: 0),
            type: .vacation,
            creditedOverrideSeconds: 6 * 3600 + 15 * 60
        )
        let result = CalculationService().dayComputation(for: vacation, allEntries: [vacation], settings: settings)

        if case let .ok(valueSeconds, _) = result {
            XCTAssertEqual(valueSeconds, 6 * 3600 + 15 * 60)
        } else {
            XCTFail("Expected override to have priority over fixed vacation value.")
        }
    }

    func testMonthlyNetUsesAllowanceForTaxAndPensionBase() {
        let service = CalculationService()
        let net = service.monthlyNetEuro(
            grossEuro: 3000,
            bonusesEuro: 0,
            wageTaxPercent: 20,
            pensionPercent: 10,
            monthlyAllowanceEuro: 1000
        )
        XCTAssertEqual(net, 2400, accuracy: 0.001)
    }

    func testMonthlyNetHasNoTaxOrPensionWhenGrossBelowAllowance() {
        let service = CalculationService()
        let net = service.monthlyNetEuro(
            grossEuro: 900,
            bonusesEuro: 0,
            wageTaxPercent: 20,
            pensionPercent: 10,
            monthlyAllowanceEuro: 1000
        )
        XCTAssertEqual(net, 900, accuracy: 0.001)
    }

    func testCalculationContextMatchesLegacyDayAndPeriodValues() {
        let service = CalculationService(calendar: calendar)
        let settings = Settings(
            payMode: .hourly,
            hourlyRateCents: 2000,
            vacationLookbackCount: 1,
            vacationCreditingMode: .lookback13Weeks,
            countMissingAsZero: true,
            strictHistoryRequired: false
        )
        let workDay = DayEntry(date: dateFrom(year: 2026, month: 5, day: 12), type: .work)
        workDay.shiftStart = dateTimeFrom(year: 2026, month: 5, day: 12, hour: 8)
        workDay.shiftEnd = dateTimeFrom(year: 2026, month: 5, day: 12, hour: 16)
        workDay.breakSeconds = 30 * 60

        let vacation = DayEntry(date: dateFrom(year: 2026, month: 5, day: 19), type: .vacation)
        let entries = [workDay, vacation]
        let entriesByDate = service.makeEntriesByDateLookup(from: entries)
        var context = service.makeContext(entries: entries, settings: settings)

        XCTAssertEqual(
            context.dayComputation(for: CalculationInputSnapshot(workDay)),
            service.dayComputation(for: workDay, entriesByDate: entriesByDate, settings: settings)
        )
        XCTAssertEqual(
            context.dayComputation(for: CalculationInputSnapshot(vacation)),
            service.dayComputation(for: vacation, entriesByDate: entriesByDate, settings: settings)
        )
        XCTAssertEqual(
            context.periodSummary(
                from: dateFrom(year: 2026, month: 5, day: 1),
                to: dateFrom(year: 2026, month: 5, day: 31).addingTimeInterval(86399)
            ),
            service.periodSummary(
                entries: entries,
                from: dateFrom(year: 2026, month: 5, day: 1),
                to: dateFrom(year: 2026, month: 5, day: 31).addingTimeInterval(86399),
                settings: settings
            )
        )
    }

    func testCalculationContextReflectsChangedReferenceEntry() {
        let service = CalculationService(calendar: calendar)
        let settings = Settings(
            payMode: .hourly,
            hourlyRateCents: 2000,
            vacationLookbackCount: 1,
            vacationCreditingMode: .lookback13Weeks,
            countMissingAsZero: true,
            strictHistoryRequired: false
        )
        let target = DayEntry(date: dateFrom(year: 2026, month: 5, day: 19), type: .vacation)
        let reference = DayEntry(date: dateFrom(year: 2026, month: 5, day: 12), type: .work)
        reference.manualWorkedSeconds = 6 * 3600

        var firstContext = service.makeContext(entries: [target, reference], settings: settings)
        XCTAssertEqual(firstContext.dayComputation(for: CalculationInputSnapshot(target)).valueSecondsOrZero, 6 * 3600)

        reference.manualWorkedSeconds = 8 * 3600
        var secondContext = service.makeContext(entries: [target, reference], settings: settings)
        XCTAssertEqual(secondContext.dayComputation(for: CalculationInputSnapshot(target)).valueSecondsOrZero, 8 * 3600)
    }

    func testCalculationContextReflectsChangedSettings() {
        let service = CalculationService(calendar: calendar)
        let day = DayEntry(date: dateFrom(year: 2026, month: 5, day: 12), type: .work)
        day.shiftStart = dateTimeFrom(year: 2026, month: 5, day: 12, hour: 8)
        day.shiftEnd = dateTimeFrom(year: 2026, month: 5, day: 12, hour: 16)
        day.breakSeconds = 0

        let breakSettings = Settings(payMode: .hourly, hourlyRateCents: 2000, calculateBreaks: true)
        var breakContext = service.makeContext(entries: [day], settings: breakSettings)
        XCTAssertEqual(breakContext.dayComputation(for: CalculationInputSnapshot(day)).valueSecondsOrZero, 7 * 3600 + 30 * 60)

        let grossSettings = Settings(payMode: .hourly, hourlyRateCents: 2000, calculateBreaks: false)
        var grossContext = service.makeContext(entries: [day], settings: grossSettings)
        XCTAssertEqual(grossContext.dayComputation(for: CalculationInputSnapshot(day)).valueSecondsOrZero, 8 * 3600)
    }

    private func date(daysBack: Int) -> Date {
        Calendar.current.startOfDay(for: Date().addingTimeInterval(Double(daysBack * -86400)))
    }

    private func dateFrom(year: Int, month: Int, day: Int) -> Date {
        let comps = DateComponents(calendar: calendar, year: year, month: month, day: day)
        return comps.date ?? Date()
    }

    private func storedDayDateFrom(year: Int, month: Int, day: Int) -> Date {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let comps = DateComponents(calendar: utc, year: year, month: month, day: day)
        return comps.date ?? dateFrom(year: year, month: month, day: day)
    }

    private func dateTimeFrom(year: Int, month: Int, day: Int, hour: Int, minute: Int = 0) -> Date {
        let comps = DateComponents(calendar: calendar, year: year, month: month, day: day, hour: hour, minute: minute)
        return comps.date ?? Date()
    }
}
