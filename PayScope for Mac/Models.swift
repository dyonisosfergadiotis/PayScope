import Foundation
import SwiftUI

extension Notification.Name {
    static let menuBarSnapshotReloadRequested = Notification.Name("menuBarSnapshotReloadRequested")
    static let menuBarSnapshotDidReload = Notification.Name("menuBarSnapshotDidReload")
    static let menuBarSnapshotReloadFailed = Notification.Name("menuBarSnapshotReloadFailed")
}

enum DayType: String, Codable, CaseIterable, Identifiable {
    case work
    case manual
    case vacation
    case holiday
    case sick

    var id: String { rawValue }

    var label: String {
        switch self {
        case .work: return "Arbeit"
        case .manual: return "Manuell"
        case .vacation: return "Urlaub"
        case .holiday: return "Feiertag"
        case .sick: return "Krank"
        }
    }

    var icon: String {
        switch self {
        case .work: return "briefcase.fill"
        case .manual: return "square.and.pencil"
        case .vacation: return "sun.max.fill"
        case .holiday: return "flag.fill"
        case .sick: return "cross.case.fill"
        }
    }

    var tint: Color {
        switch self {
        case .work: return .blue
        case .manual: return .purple
        case .vacation: return .mint
        case .holiday: return .orange
        case .sick: return .red
        }
    }

    nonisolated static func fromPersistedRaw(_ raw: String) -> DayType? {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "work", "arbeit":
            return .work
        case "manual", "manuell":
            return .manual
        case "vacation", "urlaub":
            return .vacation
        case "holiday", "feiertag":
            return .holiday
        case "sick", "krank":
            return .sick
        default:
            return DayType(rawValue: normalized)
        }
    }
}

enum PayMode: String, Codable, CaseIterable, Identifiable {
    case hourly
    case monthly

    var id: String { rawValue }

    var label: String {
        switch self {
        case .hourly: return "Stündlich"
        case .monthly: return "Monatlich"
        }
    }
}

enum HolidayCreditingMode: String, Codable, CaseIterable, Identifiable {
    case fixedValue
    case lookback13Weeks
    case zero
    case weeklyTargetDistributed

    static var allCases: [HolidayCreditingMode] {
        [.fixedValue, .lookback13Weeks]
    }

    var id: String { rawValue }

    var label: String {
        switch self {
        case .fixedValue, .weeklyTargetDistributed, .zero: return "Hat festen Wert"
        case .lookback13Weeks: return "Folgt 13-Wochen-Regel"
        }
    }
}

enum VacationCreditingMode: String, Codable, CaseIterable, Identifiable {
    case lookback13Weeks
    case fixedValue

    var id: String { rawValue }

    var label: String {
        switch self {
        case .lookback13Weeks: return "Folgt 13-Wochen-Regel"
        case .fixedValue: return "Hat festen Wert"
        }
    }
}

enum ThemeAccent: String, Codable, CaseIterable, Identifiable {
    case system
    case monochrome
    case blue
    case green
    case purple
    case orange
    case pink
    case teal
    case red
    case indigo

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .system: return .accentColor
        case .monochrome: return .primary
        case .blue: return .blue
        case .green: return .green
        case .purple: return .purple
        case .orange: return .orange
        case .pink: return Color(red: 1.0, green: 0.36, blue: 0.64)
        case .teal: return .teal
        case .red: return .red
        case .indigo: return .indigo
        }
    }

    var label: String {
        switch self {
        case .system: return "System"
        case .monochrome: return "Schwarz/Weiß"
        case .blue: return "Blau"
        case .green: return "Grün"
        case .purple: return "Lila"
        case .orange: return "Orange"
        case .pink: return "Pink"
        case .teal: return "Türkis"
        case .red: return "Rot"
        case .indigo: return "Indigo"
        }
    }
}

struct ShiftCategoryColor: RawRepresentable, Codable, Equatable {
    let rawValue: String

    nonisolated init?(rawValue: String) {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isNamedColor(value) || Self.hexComponents(from: value) != nil else {
            return nil
        }
        self.rawValue = value
    }

    static let monochrome = ShiftCategoryColor(named: "monochrome")
    static let mint = ShiftCategoryColor(named: "mint")
    static let sage = ShiftCategoryColor(named: "sage")
    static let sky = ShiftCategoryColor(named: "sky")
    static let aqua = ShiftCategoryColor(named: "aqua")
    static let lavender = ShiftCategoryColor(named: "lavender")
    static let lilac = ShiftCategoryColor(named: "lilac")
    static let blush = ShiftCategoryColor(named: "blush")
    static let peach = ShiftCategoryColor(named: "peach")
    static let butter = ShiftCategoryColor(named: "butter")
    static let coral = ShiftCategoryColor(named: "coral")

    var color: Color {
        if let components = Self.hexComponents(from: rawValue) {
            return Color(
                red: components.red,
                green: components.green,
                blue: components.blue,
                opacity: components.alpha
            )
        }

        switch rawValue.lowercased() {
        case "mint": return Color(red: 0.22, green: 0.78, blue: 0.56)
        case "sage": return Color(red: 0.46, green: 0.72, blue: 0.30)
        case "sky": return Color(red: 0.24, green: 0.58, blue: 0.92)
        case "aqua": return Color(red: 0.16, green: 0.72, blue: 0.78)
        case "lavender": return Color(red: 0.52, green: 0.42, blue: 0.88)
        case "lilac": return Color(red: 0.70, green: 0.38, blue: 0.86)
        case "blush": return Color(red: 0.90, green: 0.32, blue: 0.54)
        case "peach": return Color(red: 0.94, green: 0.52, blue: 0.30)
        case "butter": return Color(red: 0.88, green: 0.70, blue: 0.16)
        case "coral": return Color(red: 0.90, green: 0.34, blue: 0.30)
        default: return .primary
        }
    }

    nonisolated init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let value = try container.decode(String.self)
        guard let color = ShiftCategoryColor(rawValue: value) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported shift category color: \(value)"
            )
        }
        self = color
    }

    nonisolated func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    private init(named value: String) {
        rawValue = value
    }

    nonisolated private static func isNamedColor(_ value: String) -> Bool {
        switch value.lowercased() {
        case "monochrome", "mint", "sage", "sky", "aqua", "lavender",
             "lilac", "blush", "peach", "butter", "coral":
            return true
        default:
            return false
        }
    }

    nonisolated private static func hexComponents(from value: String) -> (red: Double, green: Double, blue: Double, alpha: Double)? {
        var hex = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if hex.hasPrefix("#") {
            hex.removeFirst()
        } else if hex.lowercased().hasPrefix("0x") {
            hex.removeFirst(2)
        }

        let hexadecimalDigits = CharacterSet(charactersIn: "0123456789ABCDEFabcdef")
        guard [3, 4, 6, 8].contains(hex.count),
              hex.unicodeScalars.allSatisfy(hexadecimalDigits.contains),
              let parsed = UInt64(hex, radix: 16) else {
            return nil
        }

        let red: UInt64
        let green: UInt64
        let blue: UInt64
        let alpha: UInt64

        switch hex.count {
        case 3, 4:
            red = ((parsed >> (hex.count == 4 ? 12 : 8)) & 0xF) * 17
            green = ((parsed >> (hex.count == 4 ? 8 : 4)) & 0xF) * 17
            blue = ((parsed >> (hex.count == 4 ? 4 : 0)) & 0xF) * 17
            alpha = hex.count == 4 ? (parsed & 0xF) * 17 : 255
        case 6, 8:
            red = (parsed >> (hex.count == 8 ? 24 : 16)) & 0xFF
            green = (parsed >> (hex.count == 8 ? 16 : 8)) & 0xFF
            blue = (parsed >> (hex.count == 8 ? 8 : 0)) & 0xFF
            alpha = hex.count == 8 ? parsed & 0xFF : 255
        default:
            return nil
        }

        return (
            Double(red) / 255,
            Double(green) / 255,
            Double(blue) / 255,
            Double(alpha) / 255
        )
    }
}

enum CalendarCellDisplayMode: String, Codable, CaseIterable, Identifiable {
    case dot
    case hours
    case pay
    case startTime
    case endTime
    case startAndEndTime

    var id: String { rawValue }

    var label: String {
        switch self {
        case .dot: return "Icon"
        case .hours: return "Stunden"
        case .pay: return "Geld"
        case .startTime: return "Startzeit"
        case .endTime: return "Endzeit"
        case .startAndEndTime: return "Start & Ende"
        }
    }
}

enum CalendarHoursBreakMode: String, Codable, CaseIterable, Identifiable {
    case withoutBreak
    case withBreak

    var id: String { rawValue }

    var label: String {
        switch self {
        case .withoutBreak: return "Ohne Pause"
        case .withBreak: return "Mit Pause"
        }
    }
}

final class TimeSegment {
    var start: Date = Date()
    var end: Date = Date()
    var breakSeconds: Int = 0

    init(start: Date = Date(), end: Date = Date(), breakSeconds: Int = 0) {
        self.start = start
        self.end = end
        self.breakSeconds = breakSeconds
    }
}

final class DayEntry {
    var date: Date = Date()
    var type: DayType = DayType.work
    var notes: String = ""
    var segments: [TimeSegment] = []
    var manualWorkedSeconds: Int?
    var creditedOverrideSeconds: Int?
    var shiftStart: Date?
    var shiftEnd: Date?
    var breakSeconds: Int?
    var alwaysApplyFifteenMinuteBuffer: Bool?

    init(
        date: Date = Date(),
        type: DayType = DayType.work,
        notes: String = "",
        segments: [TimeSegment] = [],
        manualWorkedSeconds: Int? = nil,
        creditedOverrideSeconds: Int? = nil,
        shiftStart: Date? = nil,
        shiftEnd: Date? = nil,
        breakSeconds: Int? = nil,
        alwaysApplyFifteenMinuteBuffer: Bool? = nil
    ) {
        self.date = date.startOfDayUTC()
        self.type = type
        self.notes = ""
        self.segments = segments
        self.manualWorkedSeconds = manualWorkedSeconds
        self.creditedOverrideSeconds = creditedOverrideSeconds
        self.shiftStart = shiftStart
        self.shiftEnd = shiftEnd
        self.breakSeconds = breakSeconds
        self.alwaysApplyFifteenMinuteBuffer = alwaysApplyFifteenMinuteBuffer
    }

    var isEmptyTrackedDay: Bool {
        if let manualWorkedSeconds, manualWorkedSeconds > 0 { return false }
        if let shiftStart, let shiftEnd, shiftEnd > shiftStart { return false }
        return segments.isEmpty
    }
}

final class Settings {
    var hasCompletedOnboarding: Bool = false
    var payMode: PayMode = PayMode.hourly
    var hourlyRateCents: Int?
    var monthlySalaryCents: Int?
    var weeklyTargetSeconds: Int?
    var vacationLookbackCount: Int = 13
    var vacationCreditingMode: VacationCreditingMode?
    var vacationFixedSeconds: Int?
    var countMissingAsZero: Bool = true
    var strictHistoryRequired: Bool = true
    var calculateBreaks: Bool?
    var holidayCreditingMode: HolidayCreditingMode = HolidayCreditingMode.fixedValue
    var holidayFixedSeconds: Int?
    var scheduledWorkdaysCount: Int = 5
    var themeAccent: ThemeAccent = ThemeAccent.system
    var workCategoryColor: ShiftCategoryColor?
    var manualCategoryColor: ShiftCategoryColor?
    var vacationCategoryColor: ShiftCategoryColor?
    var holidayCategoryColor: ShiftCategoryColor?
    var sickCategoryColor: ShiftCategoryColor?
    var calendarCellDisplayMode: CalendarCellDisplayMode?
    var calendarHoursBreakMode: CalendarHoursBreakMode?
    var showCalendarWeekNumbers: Bool?
    var showCalendarWeekHours: Bool?
    var showCalendarWeekPay: Bool?
    var alwaysApplyFifteenMinuteBuffer: Bool?
    var holidayCountryCode: String?
    var holidaySubdivisionCode: String?
    var autoSetHolidayCategory: Bool?
    var markPaidHolidays: Bool?
    var paidHolidayWeekdayMask: Int?
    var netWageTaxPercent: Double?
    var netPensionPercent: Double?
    var netMonthlyAllowanceEuro: Double?
    var netBonusesCSV: String?

    init(
        hasCompletedOnboarding: Bool = false,
        payMode: PayMode = .hourly,
        hourlyRateCents: Int? = nil,
        monthlySalaryCents: Int? = nil,
        weeklyTargetSeconds: Int? = nil,
        vacationLookbackCount: Int = 13,
        vacationCreditingMode: VacationCreditingMode = .lookback13Weeks,
        vacationFixedSeconds: Int? = nil,
        countMissingAsZero: Bool = true,
        strictHistoryRequired: Bool = true,
        calculateBreaks: Bool = true,
        holidayCreditingMode: HolidayCreditingMode = .fixedValue,
        holidayFixedSeconds: Int? = nil,
        scheduledWorkdaysCount: Int = 5,
        themeAccent: ThemeAccent = .system,
        workCategoryColor: ShiftCategoryColor? = nil,
        manualCategoryColor: ShiftCategoryColor? = .lavender,
        vacationCategoryColor: ShiftCategoryColor? = .monochrome,
        holidayCategoryColor: ShiftCategoryColor? = .peach,
        sickCategoryColor: ShiftCategoryColor? = .blush,
        calendarCellDisplayMode: CalendarCellDisplayMode? = .dot,
        calendarHoursBreakMode: CalendarHoursBreakMode = .withoutBreak,
        showCalendarWeekNumbers: Bool = false,
        showCalendarWeekHours: Bool = false,
        showCalendarWeekPay: Bool = false,
        alwaysApplyFifteenMinuteBuffer: Bool? = false,
        holidayCountryCode: String? = "DE",
        holidaySubdivisionCode: String? = nil,
        autoSetHolidayCategory: Bool = false,
        markPaidHolidays: Bool = false,
        paidHolidayWeekdayMask: Int? = nil,
        netWageTaxPercent: Double? = nil,
        netPensionPercent: Double? = nil,
        netMonthlyAllowanceEuro: Double? = nil,
        netBonusesCSV: String? = nil
    ) {
        self.hasCompletedOnboarding = hasCompletedOnboarding
        self.payMode = payMode
        self.hourlyRateCents = hourlyRateCents
        self.monthlySalaryCents = monthlySalaryCents
        self.weeklyTargetSeconds = weeklyTargetSeconds
        self.vacationLookbackCount = vacationLookbackCount
        self.vacationCreditingMode = vacationCreditingMode
        self.vacationFixedSeconds = vacationFixedSeconds.map { max(0, $0) }
        self.countMissingAsZero = countMissingAsZero
        self.strictHistoryRequired = strictHistoryRequired
        self.calculateBreaks = calculateBreaks
        self.holidayCreditingMode = holidayCreditingMode
        self.holidayFixedSeconds = holidayFixedSeconds.map { max(0, $0) }
        self.scheduledWorkdaysCount = min(max(scheduledWorkdaysCount, 1), 7)
        self.themeAccent = themeAccent
        self.workCategoryColor = workCategoryColor
        self.manualCategoryColor = manualCategoryColor
        self.vacationCategoryColor = vacationCategoryColor
        self.holidayCategoryColor = holidayCategoryColor
        self.sickCategoryColor = sickCategoryColor
        self.calendarCellDisplayMode = calendarCellDisplayMode
        self.calendarHoursBreakMode = calendarHoursBreakMode
        self.showCalendarWeekNumbers = showCalendarWeekNumbers
        self.showCalendarWeekHours = showCalendarWeekHours
        self.showCalendarWeekPay = showCalendarWeekPay
        self.alwaysApplyFifteenMinuteBuffer = alwaysApplyFifteenMinuteBuffer
        self.holidayCountryCode = holidayCountryCode
        self.holidaySubdivisionCode = holidaySubdivisionCode
        self.autoSetHolidayCategory = autoSetHolidayCategory
        self.markPaidHolidays = markPaidHolidays
        self.paidHolidayWeekdayMask = Settings.sanitizedWeekdayMask(paidHolidayWeekdayMask)
        self.netWageTaxPercent = netWageTaxPercent
        self.netPensionPercent = netPensionPercent
        self.netMonthlyAllowanceEuro = netMonthlyAllowanceEuro
        self.netBonusesCSV = netBonusesCSV
    }
}

extension Settings {
    func categoryColor(for type: DayType) -> Color {
        switch type {
        case .work:
            return workCategoryColor?.color ?? .primary
        case .manual:
            return (manualCategoryColor ?? .lavender).color
        case .vacation:
            return (vacationCategoryColor ?? .monochrome).color
        case .holiday:
            return (holidayCategoryColor ?? .peach).color
        case .sick:
            return (sickCategoryColor ?? .blush).color
        }
    }

    var effectiveVacationCreditingMode: VacationCreditingMode {
        vacationCreditingMode ?? .lookback13Weeks
    }

    var effectiveVacationFixedSeconds: Int {
        max(0, vacationFixedSeconds ?? 0)
    }

    var effectiveHolidayCreditingMode: HolidayCreditingMode {
        switch holidayCreditingMode {
        case .lookback13Weeks:
            return .lookback13Weeks
        case .fixedValue, .weeklyTargetDistributed, .zero:
            return .fixedValue
        }
    }

    var effectiveHolidayFixedSeconds: Int {
        if let holidayFixedSeconds {
            return max(0, holidayFixedSeconds)
        }
        if holidayCreditingMode == .zero {
            return 0
        }
        return distributedHolidaySeconds
    }

    private var distributedHolidaySeconds: Int {
        guard let weeklyTargetSeconds, weeklyTargetSeconds > 0 else { return 0 }
        let safeWorkdays = max(1, scheduledWorkdaysCount)
        return Int((Double(weeklyTargetSeconds) / Double(safeWorkdays)).rounded())
    }

    var effectiveCalendarHoursBreakMode: CalendarHoursBreakMode {
        calendarHoursBreakMode ?? .withoutBreak
    }

    var effectiveCalculateBreaks: Bool {
        calculateBreaks ?? true
    }

    var effectiveShowCalendarWeekNumbers: Bool {
        showCalendarWeekNumbers ?? false
    }

    var effectiveShowCalendarWeekHours: Bool {
        showCalendarWeekHours ?? false
    }

    var effectiveShowCalendarWeekPay: Bool {
        showCalendarWeekPay ?? false
    }

    var effectiveAlwaysApplyFifteenMinuteBuffer: Bool {
        alwaysApplyFifteenMinuteBuffer ?? false
    }

    var effectiveMarkPaidHolidays: Bool {
        markPaidHolidays ?? false
    }

    var effectiveAutoSetHolidayCategory: Bool {
        autoSetHolidayCategory ?? false
    }

    var effectivePaidHolidayWeekdayMask: Int {
        let fallbackMask = Self.defaultWeekdayMask(
            scheduledWorkdaysCount: scheduledWorkdaysCount
        )
        return Self.sanitizedWeekdayMask(paidHolidayWeekdayMask) ?? fallbackMask
    }

    func isPaidHolidayWeekday(_ date: Date, calendar: Calendar = .current) -> Bool {
        let weekday = calendar.component(.weekday, from: date.startOfDayLocal(calendar: calendar))
        return isPaidHolidayWeekday(weekday: weekday)
    }

    func isPaidHolidayWeekday(weekday: Int) -> Bool {
        guard (1...7).contains(weekday) else { return false }
        let bit = 1 << (weekday - 1)
        return (effectivePaidHolidayWeekdayMask & bit) != 0
    }

    func updatingPaidHolidayWeekdayMask(weekday: Int, isSelected: Bool) -> Int {
        guard (1...7).contains(weekday) else {
            return effectivePaidHolidayWeekdayMask
        }
        let bit = 1 << (weekday - 1)
        var mask = effectivePaidHolidayWeekdayMask
        if isSelected {
            mask |= bit
        } else {
            mask &= ~bit
        }
        return Self.sanitizedWeekdayMask(mask) ?? 0
    }

    private static func sanitizedWeekdayMask(_ value: Int?) -> Int? {
        guard let value else { return nil }
        return value & 0b1111111
    }

    private static func defaultWeekdayMask(scheduledWorkdaysCount: Int) -> Int {
        let count = min(max(scheduledWorkdaysCount, 1), 7)
        let orderedWeekdays = [2, 3, 4, 5, 6, 7, 1]

        var mask = 0
        for weekday in orderedWeekdays.prefix(count) {
            mask |= (1 << (weekday - 1))
        }
        return mask
    }
}

final class HolidayCalendarDay {
    var key: String = ""
    var date: Date = Date()
    var localName: String = ""
    var countryCode: String = ""
    var subdivisionCode: String?
    var sourceYear: Int = 0

    init(
        date: Date = Date(),
        localName: String = "",
        countryCode: String = "",
        subdivisionCode: String?,
        sourceYear: Int = 0
    ) {
        let normalizedDate = date.startOfDayUTC()
        let normalizedCountry = countryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let normalizedSubdivision = subdivisionCode?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

        self.date = normalizedDate
        self.localName = localName
        self.countryCode = normalizedCountry
        self.subdivisionCode = normalizedSubdivision
        self.sourceYear = sourceYear
        self.key = HolidayCalendarDay.makeKey(
            date: normalizedDate,
            countryCode: normalizedCountry,
            subdivisionCode: normalizedSubdivision
        )
    }

    static func makeKey(date: Date, countryCode: String, subdivisionCode: String?) -> String {
        let dayKey = date.startOfDayUTC().utcDayKey
        let subdivisionPart = subdivisionCode?.uppercased() ?? "ALL"
        return "\(countryCode.uppercased())-\(subdivisionPart)-\(dayKey)"
    }
}

final class NetWageMonthConfig {
    var monthStart: Date = Date()
    var wageTaxPercent: Double?
    var pensionPercent: Double?
    var monthlyAllowanceEuro: Double?
    var bonusesCSV: String = ""

    init(
        monthStart: Date = Date(),
        wageTaxPercent: Double? = nil,
        pensionPercent: Double? = nil,
        monthlyAllowanceEuro: Double? = nil,
        bonusesCSV: String = ""
    ) {
        self.monthStart = monthStart.startOfMonthUTC()
        self.wageTaxPercent = wageTaxPercent
        self.pensionPercent = pensionPercent
        self.monthlyAllowanceEuro = monthlyAllowanceEuro
        self.bonusesCSV = bonusesCSV
    }
}

extension Date {
    var utcDayKey: String {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let comps = utc.dateComponents([.year, .month, .day], from: self)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }

    func startOfDayUTC() -> Date {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let comps = utc.dateComponents([.year, .month, .day], from: self)
        return utc.date(from: comps) ?? self
    }

    func startOfDayLocal(calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: self)
    }

    func localDayKey(calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: self)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }

    func isSameLocalDay(as other: Date, calendar: Calendar = .current) -> Bool {
        calendar.isDate(self, inSameDayAs: other)
    }

    func startOfMonthLocal(calendar: Calendar = .current) -> Date {
        let components = calendar.dateComponents([.year, .month], from: self)
        return calendar.date(from: components)?.startOfDayLocal(calendar: calendar) ?? startOfDayLocal(calendar: calendar)
    }

    func startOfMonthUTC() -> Date {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let comps = utc.dateComponents([.year, .month], from: self)
        return utc.date(from: comps)?.startOfDayUTC() ?? startOfDayUTC()
    }

    func addingDays(_ days: Int, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: days, to: self) ?? self
    }
}
