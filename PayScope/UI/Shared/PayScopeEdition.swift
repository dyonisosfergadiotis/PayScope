import SwiftUI

/// The "PayScope Classic" target is built from the same sources with
/// `PAYSCOPE_CLASSIC` and keeps the 1.6.2 calendar and settings.
enum PayScopeEdition {
    #if PAYSCOPE_CLASSIC
    static let isClassic = true
    #else
    static let isClassic = false
    #endif
}

enum CalendarLayout: String, CaseIterable, Identifiable {
    case month
    case classic
    case agenda

    static let storageKey = "payscope.calendar.layout"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .month: "Minimal"
        case .agenda: "Agenda"
        case .classic: "Klassisch"
        }
    }
}
