import SwiftUI
import WidgetKit

struct PayScopeWidgetProvider: TimelineProvider {
    func placeholder(in _: Context) -> PayScopeWidgetEntry {
        PayScopeWidgetEntry(date: .now, schedule: .sample(around: .now))
    }

    func getSnapshot(in context: Context, completion: @escaping (PayScopeWidgetEntry) -> Void) {
        let now = Date()
        let stored = PayScopeWidgetStore.load()
        completion(PayScopeWidgetEntry(date: now, schedule: stored ?? (context.isPreview ? .sample(around: now) : nil)))
    }

    func getTimeline(in _: Context, completion: @escaping (Timeline<PayScopeWidgetEntry>) -> Void) {
        let now = Date()
        guard let schedule = PayScopeWidgetStore.load() else {
            completion(Timeline(
                entries: [PayScopeWidgetEntry(date: now, schedule: nil)],
                policy: .after(now.addingTimeInterval(3_600))
            ))
            return
        }

        let entries = schedule.timelineDates(from: now).map { PayScopeWidgetEntry(date: $0, schedule: schedule) }
        // The entries already cover the coming days; ask again long before they run out.
        let refresh = min(now.addingTimeInterval(12 * 3_600), entries.count > 1 ? entries[entries.count - 1].date : .distantFuture)
        completion(Timeline(entries: entries, policy: .after(refresh)))
    }
}

/// Keeps the APNs token for the app, which owns the authenticated server connection.
/// A push itself needs no handling: WidgetKit reloads the timelines.
struct PayScopeWidgetPushHandler: WidgetPushHandler {
    func pushTokenDidChange(_ pushInfo: WidgetPushInfo, widgets: [WidgetInfo]) {
        PayScopeWidgetStore.savePushToken(widgets.isEmpty ? nil : pushInfo.token)
    }
}

// The `kind` strings predate these widgets. Changing them would remove widgets
// people have already placed.

struct PayScope_WidgetsInlineLockScreen: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PayScopeInlineLockScreenWidget", provider: PayScopeWidgetProvider()) { entry in
            InlineWidgetView(entry: entry)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Schicht")
        .description("Laufende oder nächste Schicht über der Uhrzeit.")
        .supportedFamilies([.accessoryInline])
        .pushHandler(PayScopeWidgetPushHandler.self)
    }
}

struct PayScope_WidgetsRectangularLockScreen: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PayScopeRectangularLockScreenWidget", provider: PayScopeWidgetProvider()) { entry in
            AccessoryContent(entry: entry)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Schicht")
        .description("Countdown und Fortschritt deiner Schicht.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular])
        .pushHandler(PayScopeWidgetPushHandler.self)
    }
}

private struct AccessoryContent: View {
    @Environment(\.widgetFamily) private var family
    let entry: PayScopeWidgetEntry

    var body: some View {
        if family == .accessoryCircular {
            CircularWidgetView(entry: entry)
        } else {
            RectangularWidgetView(entry: entry)
        }
    }
}

struct PayScope_CurrentShiftCardWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PayScopeCurrentShiftCardWidget", provider: PayScopeWidgetProvider()) { entry in
            HomeContent(entry: entry) { CurrentShiftWidgetView(entry: entry, family: $0) }
        }
        .configurationDisplayName("Schicht")
        .description("Restzeit, Fortschritt und Verdienst der laufenden Schicht.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .pushHandler(PayScopeWidgetPushHandler.self)
    }
}

struct PayScope_NextShiftWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PayScopeNextShiftWidget", provider: PayScopeWidgetProvider()) { entry in
            HomeContent(entry: entry) { UpcomingShiftsWidgetView(entry: entry, family: $0) }
        }
        .configurationDisplayName("Nächste Schichten")
        .description("Deine kommenden Schichten auf einen Blick.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .pushHandler(PayScopeWidgetPushHandler.self)
    }
}

struct PayScope_TodayPayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PayScopeTodayPayWidget", provider: PayScopeWidgetProvider()) { entry in
            HomeContent(entry: entry) { PayWidgetView(entry: entry, family: $0) }
        }
        .configurationDisplayName("Lohn")
        .description("Verdienst heute und in dieser Woche.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .pushHandler(PayScopeWidgetPushHandler.self)
    }
}

private struct HomeContent<Content: View>: View {
    @Environment(\.widgetFamily) private var family
    let entry: PayScopeWidgetEntry
    @ViewBuilder let content: (WidgetFamily) -> Content

    var body: some View {
        content(family)
            .containerBackground(for: .widget) { HomeWidgetBackground(accent: entry.accent) }
    }
}

// MARK: - Previews

private func previewEntries() -> [PayScopeWidgetEntry] {
    let now = Date()
    return [
        PayScopeWidgetEntry(date: now, schedule: .sample(around: now)),
        PayScopeWidgetEntry(date: now, schedule: .sample(around: now, startOffset: 2 * 3_600)),
        PayScopeWidgetEntry(date: now, schedule: nil)
    ]
}

#Preview("Inline", as: .accessoryInline) { PayScope_WidgetsInlineLockScreen() } timeline: {
    previewEntries()[0]; previewEntries()[1]; previewEntries()[2]
}

#Preview("Rechteck", as: .accessoryRectangular) { PayScope_WidgetsRectangularLockScreen() } timeline: {
    previewEntries()[0]; previewEntries()[1]; previewEntries()[2]
}

#Preview("Kreis", as: .accessoryCircular) { PayScope_WidgetsRectangularLockScreen() } timeline: {
    previewEntries()[0]; previewEntries()[1]; previewEntries()[2]
}

#Preview("Schicht", as: .systemMedium) { PayScope_CurrentShiftCardWidget() } timeline: {
    previewEntries()[0]; previewEntries()[1]; previewEntries()[2]
}

#Preview("Nächste Schichten", as: .systemLarge) { PayScope_NextShiftWidget() } timeline: {
    previewEntries()[0]; previewEntries()[2]
}

#Preview("Lohn", as: .systemMedium) { PayScope_TodayPayWidget() } timeline: {
    previewEntries()[0]; previewEntries()[2]
}
