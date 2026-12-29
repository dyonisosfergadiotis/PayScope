//
//  PayScope_WidgetsLiveActivity.swift
//  PayScope Widgets
//
//  Created by Dyonisos Fergadiotis on 18.02.26.
//

import ActivityKit
import AppIntents
import WidgetKit
import SwiftUI

struct PayScope_WidgetsAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var workedTodaySeconds: Int
        var workedReferenceStart: Date
        var shiftCategoryIcon: String
        var themeAccentRawValue: String
        var shiftCategoryColorRawValue: String? = nil
        var isTimedShift: Bool? = true
        var shiftDurationSeconds: Int? = nil
        var shiftBreakSeconds: Int? = nil
        var isCompleted: Bool
        var completedPayCents: Int
        var nextShiftStart: Date?
        var nextShiftEnd: Date? = nil
        var nextShiftDurationSeconds: Int
        var nextShiftCategoryTitle: String? = nil
        var nextShiftCategoryIcon: String? = nil
        var nextShiftBreakSeconds: Int? = nil
        var isNextShiftExpanded: Bool? = false
        var isPaused: Bool
        var pauseStartedAt: Date?
    }

    var title: String
    var timelineStart: Date
    var timelineEnd: Date
    var layoutVersion: Int? = 9
}

struct PayScope_WidgetsLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PayScope_WidgetsAttributes.self) { context in
            PayScopeLiveActivityLockScreenContent(context: context)
                .containerBackground(for: .widget) { Color.clear }
                .activityBackgroundTint(.clear)
                .activitySystemActionForegroundColor(liveActivityAccent(for: context.state))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    PayScopeIsland.Symbol(context: context)
                        .padding(.leading, 4)
                        .padding(.trailing, 5) // iOS lässt selbst schon ca. 9 pt
                }
                DynamicIslandExpandedRegion(.center) {
                    PayScopeIsland.Name(context: context)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    PayScopeIsland.Status(context: context)
                        .padding(.trailing, 4)
                }
            } compactLeading: {
                if liveActivityPhase(for: context) == .completed {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(liveActivityAccent(for: context.state))
                } else {
                    switch liveActivityPhase(for: context) {
                    case .active:
                        Image(systemName: context.state.isPaused ? "pause.fill" : context.state.shiftCategoryIcon)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(liveActivityAccent(for: context.state))
                    case .upcoming:
                        Image(systemName: context.state.shiftCategoryIcon)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(liveActivityAccent(for: context.state))
                    case .completed:
                        EmptyView()
                    }
                }
            } compactTrailing: {
                switch liveActivityPhase(for: context) {
                case .completed:
                    Text(Self.nextShiftCompactString(context.state.nextShiftStart))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(liveActivityAccent(for: context.state))
                case .upcoming:
                    Text(Self.nextShiftCompactString(context.attributes.timelineStart))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(liveActivityAccent(for: context.state))
                case .active:
                    Group {
                        if context.state.isTimedShift == false {
                            Text(currencyString(cents: context.state.completedPayCents))
                        } else if context.state.isPaused, let pauseStartedAt = context.state.pauseStartedAt {
                            CompactElapsedTimerText(start: pauseStartedAt, end: context.attributes.timelineEnd)
                        } else {
                            CompactRemainingTimerText(end: context.attributes.timelineEnd)
                        }
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(liveActivityAccent(for: context.state))
                }
            } minimal: {
                Image(systemName: liveActivityPhase(for: context) == .completed ? "checkmark.circle.fill" : (context.state.isPaused ? "pause.circle.fill" : context.state.shiftCategoryIcon))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(liveActivityAccent(for: context.state))
            }
            .keylineTint(liveActivityAccent(for: context.state))
        }
        .supplementalActivityFamilies([.small, .medium])
    }

    private static func nextShiftCompactString(_ start: Date?) -> String {
        guard let start else { return "--:--" }

        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        if let dayAfterTomorrow = calendar.date(byAdding: .day, value: 2, to: today),
           start >= dayAfterTomorrow {
            return compactWeekdayTimeString(start)
        }

        return compactTimeString(start)
    }

    private static func compactWeekdayTimeString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "EE HH:mm"
        return formatter.string(from: date)
    }

    private static func compactTimeString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}

private struct PayScopeWatchLiveActivitySmallContent: View {
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    let context: ActivityViewContext<PayScope_WidgetsAttributes>
    let now: Date

    private var accent: Color {
        liveActivityAccent(for: context.state)
    }

    private var phase: LiveActivityPhase {
        liveActivityPhase(for: context, now: now)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            smallHeader

            PayScopeWatchLiveActivityProgressBar(
                accent: accent,
                progress: progress,
                isLuminanceReduced: isLuminanceReduced,
                height: 5
            )

            HStack(spacing: 8) {
                watchTime(value: timeString(context.attributes.timelineStart))
                Spacer(minLength: 0)
                if phase == .upcoming {
                    watchTime(value: compactHourDurationString(from: upcomingDurationSeconds))
                    Spacer(minLength: 0)
                }
                watchTime(
                    value: endTimeString(
                        start: context.attributes.timelineStart,
                        end: context.attributes.timelineEnd,
                        fallback: context.attributes.timelineEnd
                    )
                )
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var smallHeader: some View {
        HStack(spacing: 9) {
            Image(systemName: context.state.isPaused ? "pause.fill" : context.state.shiftCategoryIcon)
                .font(.system(size: 18, weight: .black))
                .foregroundStyle(accent)
                .frame(width: 24)
                .accessibilityHidden(true)

            if phase == .upcoming {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Nächste Schicht")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(nextShiftShortWeekdayDateString(context.attributes.timelineStart))
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.58))
                }

                Spacer(minLength: 4)

                primaryCountdown
                    .font(.system(size: 21, weight: .black, design: .rounded).monospacedDigit())
                    .foregroundStyle(accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
            } else {
                primaryCountdown
                    .font(.system(size: 38, weight: .black, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.42)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var upcomingDurationSeconds: Int {
        max(0, Int(context.attributes.timelineEnd.timeIntervalSince(context.attributes.timelineStart)))
    }

    private var progress: Double {
        switch phase {
        case .completed:
            return 1
        case .upcoming:
            return 0
        case .active:
            return context.state.isTimedShift == false ? 1 : liveActivityProgress(for: context, now: now)
        }
    }

    @ViewBuilder
    private var primaryCountdown: some View {
        switch phase {
        case .completed:
            Text(hhmmString(from: context.state.workedTodaySeconds))
        case .upcoming:
            let current = min(Date(), context.attributes.timelineStart)
            Text(timerInterval: current...context.attributes.timelineStart, countsDown: true, showsHours: true)
        case .active:
            if context.state.isTimedShift == false {
                Text(hhmmString(from: context.state.workedTodaySeconds))
            } else if context.state.isPaused, let pauseStartedAt = context.state.pauseStartedAt {
                Text(timerInterval: pauseStartedAt...context.attributes.timelineEnd, countsDown: false, showsHours: true)
            } else {
                let current = min(Date(), context.attributes.timelineEnd)
                Text(timerInterval: current...context.attributes.timelineEnd, countsDown: true, showsHours: true)
            }
        }
    }

    private func watchTime(value: String) -> some View {
        Text(value)
            .font(.system(size: 12, weight: .black, design: .rounded).monospacedDigit())
            .foregroundStyle(.white.opacity(isLuminanceReduced ? 0.70 : 0.88))
            .lineLimit(1)
            .minimumScaleFactor(0.68)
    }
}

private struct PayScopeWatchLiveActivityMediumContent: View {
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    let context: ActivityViewContext<PayScope_WidgetsAttributes>
    let now: Date

    private var accent: Color {
        liveActivityAccent(for: context.state)
    }

    private var phase: LiveActivityPhase {
        liveActivityPhase(for: context, now: now)
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = WatchLiveActivityMediumLayout(size: geometry.size)

            VStack(alignment: .leading, spacing: layout.stackSpacing) {
                watchCountdown(layout: layout)
                PayScopeWatchLiveActivityProgressBar(
                    accent: accent,
                    progress: progress,
                    isLuminanceReduced: isLuminanceReduced,
                    height: layout.progressHeight
                )
                watchTimeRow(layout: layout)
            }
            .padding(.horizontal, layout.horizontalPadding)
            .padding(.vertical, layout.verticalPadding)
        }
    }

    private func watchCountdown(layout: WatchLiveActivityMediumLayout) -> some View {
        HStack(spacing: max(10, layout.metricSpacing * 0.55)) {
            Image(systemName: context.state.isPaused ? "pause.fill" : context.state.shiftCategoryIcon)
                .font(.system(size: min(28, layout.countdownFontSize * 0.42), weight: .black))
                .foregroundStyle(accent)
                .frame(width: min(34, layout.countdownFontSize * 0.52))
                .accessibilityHidden(true)

            if phase == .upcoming {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nächste Schicht")
                        .font(.system(size: 17, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                    Text(nextShiftAbsoluteWeekdayDateString(context.attributes.timelineStart))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(isLuminanceReduced ? 0.56 : 0.68))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                primaryCountdown
                    .font(.system(size: 26, weight: .black, design: .rounded).monospacedDigit())
                    .foregroundStyle(accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
            } else {
                primaryCountdown
                    .font(.system(size: layout.countdownFontSize, weight: .black, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.40)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func watchTimeRow(layout: WatchLiveActivityMediumLayout) -> some View {
        HStack(alignment: .top, spacing: layout.metricSpacing) {
            watchMetric(value: timeString(context.attributes.timelineStart), alignment: .leading)

            Spacer(minLength: 0)

            if phase == .upcoming {
                watchMetric(
                    value: compactHourDurationString(from: upcomingDurationSeconds),
                    alignment: .center
                )
                Spacer(minLength: 0)
            }

            watchMetric(
                value: endTimeString(
                    start: context.attributes.timelineStart,
                    end: context.attributes.timelineEnd,
                    fallback: context.attributes.timelineEnd
                ),
                alignment: .trailing
            )
        }
    }

    private var upcomingDurationSeconds: Int {
        max(0, Int(context.attributes.timelineEnd.timeIntervalSince(context.attributes.timelineStart)))
    }

    private var progress: Double {
        switch phase {
        case .completed:
            return 1
        case .upcoming:
            return 0
        case .active:
            return context.state.isTimedShift == false ? 1 : liveActivityProgress(for: context, now: now)
        }
    }

    @ViewBuilder
    private var primaryCountdown: some View {
        switch phase {
        case .completed:
            Text(hhmmString(from: context.state.workedTodaySeconds))
        case .upcoming:
            let current = min(Date(), context.attributes.timelineStart)
            Text(timerInterval: current...context.attributes.timelineStart, countsDown: true, showsHours: true)
        case .active:
            if context.state.isTimedShift == false {
                Text(hhmmString(from: context.state.workedTodaySeconds))
            } else if context.state.isPaused, let pauseStartedAt = context.state.pauseStartedAt {
                Text(timerInterval: pauseStartedAt...context.attributes.timelineEnd, countsDown: false, showsHours: true)
            } else {
                let current = min(Date(), context.attributes.timelineEnd)
                Text(timerInterval: current...context.attributes.timelineEnd, countsDown: true, showsHours: true)
            }
        }
    }

    private func watchMetric(value: String, alignment: HorizontalAlignment) -> some View {
        Text(value)
            .font(.system(size: 20, weight: .black, design: .rounded).monospacedDigit())
            .foregroundStyle(.white.opacity(isLuminanceReduced ? 0.72 : 0.94))
            .lineLimit(1)
            .minimumScaleFactor(0.64)
        .frame(minWidth: 50, alignment: alignment == .trailing ? .trailing : .leading)
    }

    @ViewBuilder
    private var pauseButton: some View {
        if phase == .active && context.state.isTimedShift != false {
            if context.state.isPaused {
                Button(intent: EndPauseControlIntent()) {
                    Label("Pause Ende", systemImage: "play.fill")
                        .labelStyle(.iconOnly)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.black.opacity(0.82))
                        .frame(width: 28, height: 22)
                        .background(accent, in: Capsule())
                }
                .buttonStyle(.plain)
            } else {
                Button(intent: StartPauseControlIntent()) {
                    Label("Pause", systemImage: "pause.fill")
                        .labelStyle(.iconOnly)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.78))
                        .frame(width: 28, height: 22)
                        .background(.white.opacity(0.1), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct PayScopeWatchLiveActivityProgressBar: View {
    let accent: Color
    let progress: Double
    let isLuminanceReduced: Bool
    let height: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let clampedProgress = min(max(progress, 0), 1)
            let width = proxy.size.width * clampedProgress

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(isLuminanceReduced ? 0.10 : 0.14))

                Capsule()
                    .fill(isLuminanceReduced ? .white.opacity(0.68) : accent)
                    .frame(width: width)
            }
        }
        .frame(height: height)
    }
}

private struct WatchLiveActivityMediumLayout {
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat
    let stackSpacing: CGFloat
    let countdownFontSize: CGFloat
    let progressHeight: CGFloat
    let metricSpacing: CGFloat

    init(size: CGSize) {
        let compactness = min(max((size.height - 150) / 42, 0), 1)
        horizontalPadding = max(10, min(14, size.width * 0.055))
        verticalPadding = max(12, min(16, size.height * 0.074))
        stackSpacing = 12 + compactness * 3
        countdownFontSize = max(58, min(74, size.width * 0.32))
        progressHeight = max(6, min(8, size.height * 0.038))
        metricSpacing = max(14, min(22, size.width * 0.08))
    }
}

private struct PayScopeLiveActivityLockScreenContent: View {
    @Environment(\.activityFamily) private var activityFamily

    let context: ActivityViewContext<PayScope_WidgetsAttributes>

    private var accent: Color {
        liveActivityAccent(for: context.state)
    }

    private var phase: LiveActivityPhase {
        liveActivityPhase(for: context)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            if activityFamily == .small {
                PayScopeWatchLiveActivitySmallContent(
                    context: context,
                    now: timeline.date
                )
                .frame(maxWidth: .infinity)
            } else {
                lockScreenContent(at: timeline.date)
            }
        }
    }

    @ViewBuilder
    private func lockScreenContent(at now: Date) -> some View {
        switch liveActivityPhase(for: context, now: now) {
        case .completed:
            completedContent
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 0)
                .padding(.vertical, 2)
        case .upcoming:
            upcomingContent
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
        case .active:
            activeContent(at: now)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 0)
                .padding(.vertical, 2)
        }
    }

    @ViewBuilder
    private func activeContent(at now: Date) -> some View {
        if context.state.isTimedShift == false {
            staticStatusContent
                .padding(16)
        } else {
            timedActiveContent(at: now)
        }
    }

    private func timedActiveContent(at now: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 11) {
                    Image(systemName: context.state.shiftCategoryIcon)
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(accent)
                        .frame(width: 28, height: 28)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(activeShiftTitle)
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)

                        Text(fullWeekdayMonthDateString(context.attributes.timelineStart))
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .layoutPriority(1)

                    Spacer(minLength: 12)

                    lockScreenPrimaryCountdown
                        .frame(width: 108, alignment: .trailing)
                        .layoutPriority(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 3) {
                    PayScopeLiveActivityProgressBar(
                        accent: accent,
                        progress: liveActivityProgress(for: context, now: now),
                        timerInterval: context.attributes.timelineStart...context.attributes.timelineEnd,
                        height: 4
                    )

                    HStack(spacing: 10) {
                        lockScreenSecondaryMetric(
                            title: "Start",
                            value: "\(timeString(context.attributes.timelineStart))",
                            alignment: .leading
                        )

                        lockScreenSecondaryMetric(
                            title: "Ende",
                            value: endTimeWithUnitString(
                                start: context.attributes.timelineStart,
                                end: context.attributes.timelineEnd,
                                fallback: context.attributes.timelineEnd
                            ),
                            alignment: .trailing
                        )
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            if shouldShowNextShiftSection(at: now),
               let nextShiftStart = context.state.nextShiftStart {
                nextShiftSection(start: nextShiftStart)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.35), value: shouldShowNextShiftSection(at: now))
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var activeShiftTitle: String {
        context.attributes.title
            .replacingOccurrences(of: " heute", with: "")
            .replacingOccurrences(of: " läuft", with: "")
    }

    private func shouldShowNextShiftSection(at now: Date) -> Bool {
        guard
            let nextShiftStart = context.state.nextShiftStart,
            nextShiftStart > now,
            now >= context.attributes.timelineStart,
            now < context.attributes.timelineEnd
        else {
            return false
        }

        return context.attributes.timelineEnd.timeIntervalSince(now) <= 60 * 60
    }

    private func nextShiftSection(start: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Nächste Schicht")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(nextShiftAbsoluteWeekdayDateString(start))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)

                nextShiftMetric(title: "Start", value: timeString(start))
                nextShiftMetric(
                    title: "Dauer",
                    value: compactHourDurationString(from: context.state.nextShiftEnd.map { max(0, Int($0.timeIntervalSince(start))) } ?? context.state.nextShiftDurationSeconds)
                )
            }
            .accessibilityElement(children: .combine)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private func nextShiftMetric(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)

            Text(value)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.68)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private var lockScreenPrimaryCountdown: some View {
        Group {
            if context.state.isPaused, let pauseStartedAt = context.state.pauseStartedAt {
                PauseTimerText(start: pauseStartedAt, end: context.attributes.timelineEnd)
            } else {
                RemainingTimerText(end: context.attributes.timelineEnd)
            }
        }
        .font(.system(size: 20, weight: .black, design: .rounded).monospacedDigit())
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.58)
        .multilineTextAlignment(.trailing)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var staticStatusContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: context.state.shiftCategoryIcon)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(accent)

                Text(context.attributes.title)
                    .font(.system(size: 11, weight: .semibold))
                    .textCase(.uppercase)
                    .tracking(0.7)
                    .foregroundStyle(Color.primary.opacity(0.52))
                    .lineLimit(1)

                Spacer(minLength: 8)
            }

            HStack(alignment: .firstTextBaseline, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(hhmmString(from: context.state.workedTodaySeconds))
                        .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.66)
                    Text("h")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.primary.opacity(0.52))
                }
                .layoutPriority(2)

                Spacer(minLength: 10)

                Text(currencyString(cents: context.state.completedPayCents))
                    .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.62)
            }
        }
    }

    private var completedContent: some View {
        HStack(alignment: .center, spacing: 10) {
            PayScopeLockScreenCountdownRing(
                progress: 1,
                iconName: "checkmark",
                accent: accent
            )
            .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 2) {
                Text("Schicht beendet")
                    .font(.system(size: 17, weight: .black, design: .rounded))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                    .allowsTightening(true)

                Text("Gut gemacht!")
                    .font(.system(size: 10, weight: .black))
                    .textCase(.uppercase)
                    .tracking(0.6)
                    .foregroundStyle(Color.primary.opacity(0.72))
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            }
            .layoutPriority(2)

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text(currencyString(cents: context.state.completedPayCents))
                    .font(.system(size: 13, weight: .black, design: .rounded).monospacedDigit())
                    .foregroundStyle(accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.68)

                Text(workedHoursSummaryString(from: context.state.workedTodaySeconds))
                    .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Color.primary.opacity(0.72))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
        /*.background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(.black.opacity(0.30))
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    accent.opacity(0.18),
                                    .white.opacity(0.03),
                                    .clear
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(.white.opacity(0.14), lineWidth: 0.75)
                }
        }*/
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var upcomingContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 11) {
                Image(systemName: context.state.shiftCategoryIcon)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(accent)
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Nächste Schicht")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)

                    Text(fullWeekdayMonthDateString(context.attributes.timelineStart))
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.78)
                .layoutPriority(1)

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 2) {
                    
                    Text("Start in")
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                    RemainingTimerText(end: context.attributes.timelineStart)
                        .font(.system(size: 20, weight: .black, design: .rounded).monospacedDigit())
                        .minimumScaleFactor(0.58)
                }
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .multilineTextAlignment(.trailing)
                .frame(width: 108, alignment: .trailing)
            }

            Divider()

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                HStack(spacing: 5) {
                    Image(systemName: "play")
                    Text(timeString(context.attributes.timelineStart))
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 5) {
                    Image(systemName: "clock")
                    Text(compactHourDurationString(from: upcomingShiftDurationSeconds))
                }
                .frame(maxWidth: .infinity, alignment: .center)

                HStack(spacing: 5) {
                    Text(timeString(context.attributes.timelineEnd))
                    Image(systemName: "stop")
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.72)
        }
        .accessibilityElement(children: .combine)
    }

    private var upcomingShiftTitle: String {
        context.attributes.title
            .replacingOccurrences(of: " heute", with: "")
            .replacingOccurrences(of: " läuft", with: "")
    }

    private var upcomingShiftDurationSeconds: Int {
        max(0, Int(context.attributes.timelineEnd.timeIntervalSince(context.attributes.timelineStart)))
    }

    private func lockScreenMetric(
        value: String,
        alignment: Alignment
    ) -> some View {
        VStack(alignment: alignment.horizontal, spacing: 0) {
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(Color.primary.opacity(0.88))
                .lineLimit(1)
                .minimumScaleFactor(0.68)
        }
        .frame(maxWidth: .infinity, alignment: alignment)
    }

    private func lockScreenSecondaryMetric(
        title: String,
        value: String,
        alignment: Alignment
    ) -> some View {
        VStack(alignment: alignment.horizontal, spacing: 0) {
           /* Text(title)
                .font(.system(size: 8, weight: .semibold, design: .rounded))
                .textCase(.uppercase)
                .tracking(0.4)
*/
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: alignment)
    }

    @ViewBuilder
    private var primaryCountdown: some View {
        if context.state.isPaused, let pauseStartedAt = context.state.pauseStartedAt {
            PauseTimerText(start: pauseStartedAt, end: context.attributes.timelineEnd)
                .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.62)
        } else {
            RemainingTimerText(end: context.attributes.timelineEnd)
                .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.62)
        }
    }

    @ViewBuilder
    private var workedTimer: some View {
        if context.state.isPaused {
            Text(hhmmssString(from: context.state.workedTodaySeconds))
        } else {
            WorkedTimerText(
                start: context.state.workedReferenceStart,
                end: context.attributes.timelineEnd
            )
        }
    }

}

/// Die ausgeklappte Dynamic Island, eine View pro Region. Symbol und Zeit beginnen neben der Kamera, der Name direkt
/// darunter. Beide Textspalten haben immer zwei Zeilen, damit links und rechts auf gleicher Höhe stehen.
private enum PayScopeIsland {
    static let symbolSize: CGFloat = 68
    /// Von der Oberkante des Symbols bis zur Unterkante der Textzeilen. `.trailing` beginnt höher als `.center`.
    static let textHeight: CGFloat = 59
    /// Timer-Texte nehmen sonst die ganze Breite ein und schieben den Namen weg. Reicht für "12:34:56".
    static let timerWidth: CGFloat = 90

    static func shiftName(_ context: ActivityViewContext<PayScope_WidgetsAttributes>) -> String {
        context.attributes.title
            .replacingOccurrences(of: " heute", with: "")
            .replacingOccurrences(of: " läuft", with: "")
    }

    /// Leer für heute, "Mo" innerhalb der nächsten Woche, sonst "28.12.".
    static func dayPrefix(_ date: Date, now: Date = .now) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: now),
            to: calendar.startOfDay(for: date)
        ).day ?? 0
        if days == 0 { return "" }
        guard (1...6).contains(days) else { return "\(nextShiftAbsoluteDateString(date)) " }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "EEEEEE"
        return "\(formatter.string(from: date)) "
    }

    static func isFarAway(_ date: Date) -> Bool {
        date.timeIntervalSinceNow >= 24 * 3600
    }

    struct Symbol: View {
        let context: ActivityViewContext<PayScope_WidgetsAttributes>

        var body: some View {
            let phase = liveActivityPhase(for: context)
            let start = context.attributes.timelineStart
            let end = context.attributes.timelineEnd
            let showsProgress = phase == .active && context.state.isTimedShift != false && end > start
            let inset = showsProgress ? PayScopeSquirkleProgress.line + 3 : 0
            let tile = PayScopeIsland.symbolSize - 2 * inset
            let accent = liveActivityAccent(for: context.state)

            Image(systemName: iconName(for: phase))
                .font(.system(size: tile * 0.46, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: tile, height: tile)
                .background(accent.opacity(0.18), in: RoundedRectangle(cornerRadius: tile * 0.32))
                .frame(width: PayScopeIsland.symbolSize, height: PayScopeIsland.symbolSize)
                .overlay {
                    if showsProgress {
                        // Gleicher Mittelpunkt für beide Rundungen, damit der Abstand gleich bleibt.
                        PayScopeSquirkleProgress(
                            interval: start...end,
                            tint: accent,
                            size: PayScopeIsland.symbolSize,
                            radius: tile * 0.32 + inset
                        )
                    }
                }
                .accessibilityHidden(true)
        }

        private func iconName(for phase: LiveActivityPhase) -> String {
            if phase == .completed { return "checkmark" }
            return context.state.isPaused ? "pause.fill" : context.state.shiftCategoryIcon
        }
    }

    struct Name: View {
        let context: ActivityViewContext<PayScope_WidgetsAttributes>

        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                Text(detail)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }

        private var title: String {
            let name = PayScopeIsland.shiftName(context)
            return liveActivityPhase(for: context) == .completed ? "\(name) beendet" : name
        }

        private var detail: String {
            let start = context.attributes.timelineStart
            let range = "\(timeString(start)) – \(endTimeString(start: start, end: context.attributes.timelineEnd, fallback: context.attributes.timelineEnd))"

            switch liveActivityPhase(for: context) {
            case .completed:
                guard let next = context.state.nextShiftStart else { return "Nichts geplant" }
                return "Nächste \(PayScopeIsland.dayPrefix(next))\(timeString(next))"
            case .active:
                return context.state.isTimedShift == false ? nextShiftShortWeekdayDateString(start) : range
            case .upcoming:
                // Weit entfernte Schichten zeigen ihren Tag schon rechts.
                return PayScopeIsland.isFarAway(start) ? range : PayScopeIsland.dayPrefix(start) + range
            }
        }
    }

    struct Status: View {
        let context: ActivityViewContext<PayScope_WidgetsAttributes>

        var body: some View {
            VStack(alignment: .trailing, spacing: 2) {
                primary
                    .font(.system(.title3, design: .rounded, weight: .semibold).monospacedDigit())
                    .foregroundStyle(liveActivityAccent(for: context.state))
                Text(secondary)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: PayScopeIsland.textHeight, alignment: .bottom)
            .accessibilityElement(children: .combine)
        }

        @ViewBuilder
        private var primary: some View {
            let start = context.attributes.timelineStart
            let end = context.attributes.timelineEnd

            switch liveActivityPhase(for: context) {
            case .completed:
                Text(currencyString(cents: context.state.completedPayCents))
            case .upcoming:
                if PayScopeIsland.isFarAway(start) {
                    Text(timeString(start))
                } else {
                    timer(RemainingTimerText(end: start))
                }
            case .active:
                if context.state.isTimedShift == false {
                    Text(currencyString(cents: context.state.completedPayCents))
                } else if context.state.isPaused, let pauseStartedAt = context.state.pauseStartedAt {
                    timer(PauseTimerText(start: pauseStartedAt, end: max(pauseStartedAt, end)))
                } else {
                    timer(RemainingTimerText(end: end))
                }
            }
        }

        private var secondary: String {
            switch liveActivityPhase(for: context) {
            case .completed:
                return compactHourDurationString(from: context.state.workedTodaySeconds)
            case .upcoming:
                let start = context.attributes.timelineStart
                return PayScopeIsland.isFarAway(start) ? nextShiftShortWeekdayDateString(start) : "bis Start"
            case .active:
                if context.state.isTimedShift == false {
                    return compactHourDurationString(from: context.state.workedTodaySeconds)
                }
                return context.state.isPaused ? "Pause" : "übrig"
            }
        }

        private func timer(_ text: some View) -> some View {
            text
                .multilineTextAlignment(.trailing)
                .frame(width: PayScopeIsland.timerWidth, alignment: .trailing)
        }
    }
}

/// Fortschritt als Squirkle, im Uhrzeigersinn ab der oberen Mitte. Ohne Push laufen in einer Live Activity nur
/// Systemansichten weiter. Deshalb ist jede Seite eine lineare `ProgressView` mit ihrem Anteil der Zeit, auf den Umriss
/// maskiert.
private struct PayScopeSquirkleProgress: View {
    let interval: ClosedRange<Date>
    let tint: Color
    let size: CGFloat
    let radius: CGFloat
    static let line: CGFloat = 3.5

    /// Von der Mitte der Oberkante einmal herum: halbe Seite, drei Seiten, halbe Seite.
    private struct Side: Identifiable {
        let id: Int
        let time: ClosedRange<Double>
        let from, to: CGFloat
    }

    private static let sides = [
        Side(id: 0, time: 0...0.125, from: 0.5, to: 1),
        Side(id: 1, time: 0.125...0.375, from: 0, to: 1),
        Side(id: 2, time: 0.375...0.625, from: 0, to: 1),
        Side(id: 3, time: 0.625...0.875, from: 0, to: 1),
        Side(id: 4, time: 0.875...1, from: 0, to: 0.5),
    ]

    var body: some View {
        ZStack {
            ForEach(Self.sides) { side in
                bar(side)
                    .rotationEffect(.degrees(Double(side.id) * 90))
                    .zIndex(-Double(side.id))
            }
        }
        .frame(width: size, height: size)
        .mask { RoundedRectangle(cornerRadius: radius).strokeBorder(lineWidth: Self.line) }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    /// Als Oberseite gezeichnet. Der Balken ist dick genug, um in die runden Ecken zu reichen.
    private func bar(_ side: Side) -> some View {
        // Der Umriss verlässt die Kante vor der Ecke, die runden Balkenenden bleiben unsichtbar.
        let start = side.from == 0 ? 4 : size * side.from - 2
        let end = side.to == 1 ? size - 4 : size * side.to + 2
        return ProgressView(timerInterval: time(side.time), countsDown: false) {} currentValueLabel: {}
            .progressViewStyle(.linear)
            .tint(tint)
            .frame(width: end - start, height: 4)
            .scaleEffect(y: 4, anchor: .top)
            .offset(x: start)
            .frame(width: size, height: size, alignment: .topLeading)
            .mask { Wedge(from: side.from, to: side.to) }
    }

    private func time(_ part: ClosedRange<Double>) -> ClosedRange<Date> {
        let length = interval.upperBound.timeIntervalSince(interval.lowerBound)
        return interval.lowerBound + length * part.lowerBound...interval.lowerBound + length * part.upperBound
    }

    /// Der Teil des Quadrats zwischen Oberkante und Mitte, minimal breiter, damit keine Lücken entstehen.
    private struct Wedge: Shape {
        let from, to: CGFloat

        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.width * from, y: 0))
                path.addLine(to: CGPoint(x: rect.width * to + (to == 1 ? 0.5 : 0), y: 0))
                path.addLine(to: CGPoint(x: rect.midX + (to == 1 ? 0.5 : 0), y: rect.midY))
                path.closeSubpath()
            }
        }
    }
}

private func liveActivityPill(
    _ text: String,
    foreground: Color,
    background: Color,
    border: Color
) -> some View {
    Text(text)
        .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
        .foregroundStyle(foreground)
        .lineLimit(1)
        .minimumScaleFactor(0.72)
        .padding(.horizontal, 11)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(background)
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(border, lineWidth: 0.5)
                }
        )
}

private func shiftEndpointRow(start: Date, end: Date, foreground: Color) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
        Text("Start \(timeString(start))")
            .frame(maxWidth: .infinity, alignment: .leading)

        Text("Ende \(endTimeString(start: start, end: end, fallback: end))")
            .frame(maxWidth: .infinity, alignment: .trailing)
    }
    .font(.system(size: 10, weight: .semibold).monospacedDigit())
    .foregroundStyle(foreground)
    .lineLimit(1)
    .minimumScaleFactor(0.72)
}

private struct PayScopeLiveActivityProgressBar: View {
    let accent: Color
    let progress: Double
    var timerInterval: ClosedRange<Date>? = nil
    var height: CGFloat = 2.5

    var body: some View {
        Group {
            if let timerInterval {
                ProgressView(
                    timerInterval: timerInterval,
                    countsDown: false,
                    label: { EmptyView() },
                    currentValueLabel: { EmptyView() }
                )
                .progressViewStyle(.linear)
                .tint(accent)
                .scaleEffect(x: 1, y: height / 4, anchor: .center)
                .frame(maxWidth: .infinity)
            } else {
                ProgressView(value: min(max(progress, 0), 1))
                    .progressViewStyle(
                        PayScopeLiveActivityLinearProgressStyle(accent: accent, height: height)
                    )
            }
        }
        .frame(height: height)
    }
}

private struct PayScopeLiveActivityLinearProgressStyle: ProgressViewStyle {
    let accent: Color
    let height: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        GeometryReader { proxy in
            let progress = min(max(configuration.fractionCompleted ?? 0, 0), 1)
            let width = max(0, proxy.size.width * progress)

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height, style: .continuous)
                    .fill(.white.opacity(0.12))
                    .frame(height: height)

                RoundedRectangle(cornerRadius: height, style: .continuous)
                    .fill(accent)
                    .frame(width: width, height: height)
            }
        }
    }
}

private struct PayScopeLiveActivityProgressRing: View {
    let context: ActivityViewContext<PayScope_WidgetsAttributes>

    var body: some View {
        ProgressView(
            timerInterval: context.attributes.timelineStart...context.attributes.timelineEnd,
            countsDown: false,
            label: { EmptyView() },
            currentValueLabel: { EmptyView() }
        )
        .progressViewStyle(.circular)
        .tint(liveActivityAccent(for: context.state))
        .frame(width: 18, height: 18)
        .accessibilityLabel("Schichtfortschritt")
    }
}

private struct PayScopeDynamicIslandProgressRing: View {
    let progress: Double
    let iconName: String
    let accent: Color

    var body: some View {
        ZStack {
            Circle()
                .stroke(accent.opacity(0.20), lineWidth: 4)

            Circle()
                .trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))

            Image(systemName: iconName)
                .font(.system(size: 13, weight: .black))
                .foregroundStyle(accent)
        }
        .frame(width: 34, height: 34)
        .accessibilityHidden(true)
    }
}

private struct PayScopeLockScreenCountdownRing: View {
    let progress: Double
    var timerInterval: ClosedRange<Date>? = nil
    let iconName: String
    let accent: Color

    var body: some View {
        ZStack {
            Circle()
                .stroke(accent.opacity(0.18), lineWidth: 4)

            progressLayer

            Circle()
                .fill(accent.opacity(0.1))
                .padding(3)

            Image(systemName: iconName)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(accent)
        }
    }

    @ViewBuilder
    private var progressLayer: some View {
        if let timerInterval {
            ProgressView(
                timerInterval: timerInterval,
                countsDown: false,
                label: { EmptyView() },
                currentValueLabel: { EmptyView() }
            )
            .progressViewStyle(.circular)
            .tint(accent)
        } else {
            Circle()
                .trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(
                    accent,
                    style: StrokeStyle(lineWidth: 4, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
        }
    }
}

extension PayScope_WidgetsAttributes {
    fileprivate static var previewActive: PayScope_WidgetsAttributes {
        PayScope_WidgetsAttributes(
            title: "Arbeit heute",
            timelineStart: .now.addingTimeInterval(-3 * 3600),
            timelineEnd: .now.addingTimeInterval(5 * 3600)
        )
    }

    fileprivate static var previewFinalHour: PayScope_WidgetsAttributes {
        PayScope_WidgetsAttributes(
            title: "Arbeit heute",
            timelineStart: .now.addingTimeInterval(-7.5 * 3600),
            timelineEnd: .now.addingTimeInterval(30 * 60)
        )
    }

    fileprivate static var previewUpcoming: PayScope_WidgetsAttributes {
        PayScope_WidgetsAttributes(
            title: "Arbeit",
            timelineStart: .now.addingTimeInterval(8 * 3600),
            timelineEnd: .now.addingTimeInterval(16 * 3600)
        )
    }

    fileprivate static var previewCompleted: PayScope_WidgetsAttributes {
        PayScope_WidgetsAttributes(
            title: "Arbeit heute",
            timelineStart: .now.addingTimeInterval(-8.5 * 3600),
            timelineEnd: .now.addingTimeInterval(-30 * 60)
        )
    }

    fileprivate static var previewAllDay: PayScope_WidgetsAttributes {
        let start = Calendar.current.startOfDay(for: .now)
        return PayScope_WidgetsAttributes(
            title: "Urlaub heute",
            timelineStart: start,
            timelineEnd: Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(24 * 3600)
        )
    }
}

extension PayScope_WidgetsAttributes.ContentState {
    fileprivate static var active: PayScope_WidgetsAttributes.ContentState {
        PayScope_WidgetsAttributes.ContentState(
            workedTodaySeconds: 3 * 3600,
            workedReferenceStart: .now.addingTimeInterval(-3 * 3600),
            shiftCategoryIcon: "briefcase.fill",
            themeAccentRawValue: "blue",
            shiftCategoryColorRawValue: "blue",
            isTimedShift: true,
            isCompleted: false,
            completedPayCents: 7425,
            nextShiftStart: .now.addingTimeInterval(29 * 3600),
            nextShiftDurationSeconds: 8 * 3600,
            isPaused: false,
            pauseStartedAt: nil
        )
    }

    fileprivate static var finalHour: PayScope_WidgetsAttributes.ContentState {
        PayScope_WidgetsAttributes.ContentState(
            workedTodaySeconds: 7 * 3600 + 30 * 60,
            workedReferenceStart: .now.addingTimeInterval(-7.5 * 3600),
            shiftCategoryIcon: "briefcase.fill",
            themeAccentRawValue: "green",
            shiftCategoryColorRawValue: "green",
            isTimedShift: true,
            isCompleted: false,
            completedPayCents: 18563,
            nextShiftStart: .now.addingTimeInterval(10 * 3600),
            nextShiftEnd: .now.addingTimeInterval(18 * 3600),
            nextShiftDurationSeconds: 7 * 3600 + 30 * 60,
            nextShiftCategoryTitle: "Arbeit",
            nextShiftCategoryIcon: "briefcase.fill",
            nextShiftBreakSeconds: 30 * 60,
            isPaused: false,
            pauseStartedAt: nil
        )
    }

    fileprivate static var upcoming: PayScope_WidgetsAttributes.ContentState {
        PayScope_WidgetsAttributes.ContentState(
            workedTodaySeconds: 0,
            workedReferenceStart: .now,
            shiftCategoryIcon: "briefcase.fill",
            themeAccentRawValue: "indigo",
            shiftCategoryColorRawValue: "indigo",
            isTimedShift: true,
            shiftDurationSeconds: 7 * 3600 + 30 * 60,
            shiftBreakSeconds: 30 * 60,
            isCompleted: false,
            completedPayCents: 0,
            nextShiftStart: nil,
            nextShiftDurationSeconds: 8 * 3600,
            isPaused: false,
            pauseStartedAt: nil
        )
    }

    fileprivate static var completed: PayScope_WidgetsAttributes.ContentState {
        PayScope_WidgetsAttributes.ContentState(
            workedTodaySeconds: 8 * 3600,
            workedReferenceStart: .now.addingTimeInterval(-8.5 * 3600),
            shiftCategoryIcon: "briefcase.fill",
            themeAccentRawValue: "green",
            shiftCategoryColorRawValue: "green",
            isTimedShift: true,
            isCompleted: true,
            completedPayCents: 19800,
            nextShiftStart: .now.addingTimeInterval(10 * 3600),
            nextShiftDurationSeconds: 8 * 3600,
            isPaused: false,
            pauseStartedAt: nil
        )
    }

    fileprivate static var allDay: PayScope_WidgetsAttributes.ContentState {
        PayScope_WidgetsAttributes.ContentState(
            workedTodaySeconds: 8 * 3600,
            workedReferenceStart: Calendar.current.startOfDay(for: .now),
            shiftCategoryIcon: "sun.max.fill",
            themeAccentRawValue: "orange",
            shiftCategoryColorRawValue: "orange",
            isTimedShift: false,
            isCompleted: false,
            completedPayCents: 19800,
            nextShiftStart: .now.addingTimeInterval(34 * 3600),
            nextShiftDurationSeconds: 8 * 3600,
            isPaused: false,
            pauseStartedAt: nil
        )
    }
}

#Preview("Dynamic Island – bevorstehend", as: .dynamicIsland(.expanded), using: PayScope_WidgetsAttributes.previewUpcoming) {
    PayScope_WidgetsLiveActivity()
} contentStates: {
    PayScope_WidgetsAttributes.ContentState.upcoming
}

#Preview("Dynamic Island – laufend", as: .dynamicIsland(.expanded), using: PayScope_WidgetsAttributes.previewActive) {
    PayScope_WidgetsLiveActivity()
} contentStates: {
    PayScope_WidgetsAttributes.ContentState.active
}

#Preview("Dynamic Island – beendet", as: .dynamicIsland(.expanded), using: PayScope_WidgetsAttributes.previewCompleted) {
    PayScope_WidgetsLiveActivity()
} contentStates: {
    PayScope_WidgetsAttributes.ContentState.completed
}

#Preview("Dynamic Island – Ganztagsstatus", as: .dynamicIsland(.expanded), using: PayScope_WidgetsAttributes.previewAllDay) {
    PayScope_WidgetsLiveActivity()
} contentStates: {
    PayScope_WidgetsAttributes.ContentState.allDay
}

#Preview("Lock Screen – laufend", as: .content, using: PayScope_WidgetsAttributes.previewActive) {
    PayScope_WidgetsLiveActivity()
} contentStates: {
    PayScope_WidgetsAttributes.ContentState.active
}

#Preview("Lock Screen – letzte Stunde", as: .content, using: PayScope_WidgetsAttributes.previewFinalHour) {
    PayScope_WidgetsLiveActivity()
} contentStates: {
    PayScope_WidgetsAttributes.ContentState.finalHour
}

#Preview("Lock Screen – bevorstehend", as: .content, using: PayScope_WidgetsAttributes.previewUpcoming) {
    PayScope_WidgetsLiveActivity()
} contentStates: {
    PayScope_WidgetsAttributes.ContentState.upcoming
}

#Preview("Lock Screen – beendet", as: .content, using: PayScope_WidgetsAttributes.previewCompleted) {
    PayScope_WidgetsLiveActivity()
} contentStates: {
    PayScope_WidgetsAttributes.ContentState.completed
}

#Preview("Lock Screen – Ganztagsstatus", as: .content, using: PayScope_WidgetsAttributes.previewAllDay) {
    PayScope_WidgetsLiveActivity()
} contentStates: {
    PayScope_WidgetsAttributes.ContentState.allDay
}

private struct PayScopeLiveActivityMainView: View {
    let context: ActivityViewContext<PayScope_WidgetsAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
                .foregroundStyle(phase == .active ? .primary : liveActivityAccent(for: context.state))

            if phase == .completed {
                HStack(spacing: 8) {
                    Image(systemName: "calendar.badge.clock")
                        .foregroundStyle(Color.accentColor)
                    Text(
                        nextShiftText(
                            start: context.state.nextShiftStart,
                            workedSeconds: context.state.workedTodaySeconds,
                            completedPayCents: context.state.completedPayCents
                        )
                    )
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if phase == .upcoming {
                HStack(spacing: 8) {
                    Image(systemName: "calendar.badge.clock")
                        .foregroundStyle(Color.accentColor)
                    Text(
                        nextShiftText(
                            start: context.attributes.timelineStart,
                            workedSeconds: context.state.workedTodaySeconds,
                            completedPayCents: context.state.completedPayCents
                        )
                    )
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .lastTextBaseline, spacing: 8) {
                        if context.state.isPaused, let pauseStartedAt = context.state.pauseStartedAt {
                            PauseTimerText(start: pauseStartedAt, end: context.attributes.timelineEnd)
                                .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(liveActivityAccent(for: context.state))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        } else {
                            RemainingTimerText(end: context.attributes.timelineEnd)
                                .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(liveActivityAccent(for: context.state))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }

                        Spacer(minLength: 8)

                        if context.state.isPaused, let pauseStartedAt = context.state.pauseStartedAt {
                            PauseTimerText(start: pauseStartedAt, end: context.attributes.timelineEnd)
                                .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(liveActivityAccent(for: context.state))
                                .lineLimit(1)
                        } else {
                            WorkedTimerText(
                                start: context.state.workedReferenceStart,
                                end: context.attributes.timelineEnd
                            )
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        }
                    }

                    Text(shiftArrowRangeString(
                        start: context.attributes.timelineStart,
                        end: context.attributes.timelineEnd
                    ))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 2)
    }

    private var phase: LiveActivityPhase {
        liveActivityPhase(for: context)
    }

    private var title: String {
        switch phase {
        case .completed:
            return "Nächste Schicht"
        case .upcoming:
            return "Nächste Schicht"
        case .active:
            return context.state.isPaused ? "Pause läuft" : context.attributes.title
        }
    }
}

private struct RemainingTimerText: View {
    let end: Date

    var body: some View {
        let now = Date()
        Text(timerInterval: now...max(now, end), countsDown: true, showsHours: true)
    }
}

private struct CompactRemainingTimerText: View {
    let end: Date

    var body: some View {
        let now = Date()
        CompactTimerIntervalText(interval: now...max(now, end), countsDown: true)
    }
}

private struct WorkedTimerText: View {
    let start: Date
    let end: Date

    var body: some View {
        Text(timerInterval: start...end, countsDown: false, showsHours: true)
    }
}

private struct CompactElapsedTimerText: View {
    let start: Date
    let end: Date

    var body: some View {
        CompactTimerIntervalText(interval: start...end, countsDown: false)
    }
}

private struct CompactTimerIntervalText: View {
    let interval: ClosedRange<Date>
    let countsDown: Bool

    var body: some View {
        Text(timerInterval: interval, countsDown: countsDown, showsHours: true)
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .frame(width: 50, alignment: .trailing)
    }
}

private struct PauseTimerText: View {
    let start: Date
    let end: Date

    var body: some View {
        Text(timerInterval: start...end, countsDown: false, showsHours: true)
    }
}

private enum LiveActivityPhase {
    case upcoming
    case active
    case completed
}

private func liveActivityPhase(
    for context: ActivityViewContext<PayScope_WidgetsAttributes>,
    now: Date = .now
) -> LiveActivityPhase {
    if context.state.isCompleted || now >= context.attributes.timelineEnd {
        return .completed
    }

    if now < context.attributes.timelineStart {
        return .upcoming
    }

    return .active
}

private func liveActivityProgress(
    for context: ActivityViewContext<PayScope_WidgetsAttributes>,
    now: Date = .now
) -> Double {
    if context.state.isCompleted || now >= context.attributes.timelineEnd {
        return 1
    }

    if now <= context.attributes.timelineStart {
        return 0
    }

    let duration = max(1, context.attributes.timelineEnd.timeIntervalSince(context.attributes.timelineStart))
    let elapsed = now.timeIntervalSince(context.attributes.timelineStart)
    return min(max(elapsed / duration, 0), 1)
}

private func liveAccentColor(from rawValue: String) -> Color {
    switch rawValue {
    case "monochrome": return .primary
    case "blue": return .blue
    case "green": return .green
    case "purple": return .purple
    case "orange": return .orange
    case "pink": return Color(red: 1.0, green: 0.36, blue: 0.64)
    case "teal": return .teal
    case "red": return .red
    case "indigo": return .indigo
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
    default: return .blue
    }
}

private func liveActivityAccent(for state: PayScope_WidgetsAttributes.ContentState) -> Color {
    liveAccentColor(from: state.shiftCategoryColorRawValue ?? "monochrome")
}

private func hhmmString(from seconds: Int) -> String {
    let safe = max(0, seconds)
    let hours = safe / 3600
    let minutes = (safe % 3600) / 60
    return String(format: "%02d:%02d", hours, minutes)
}

private func hhmmssString(from seconds: Int) -> String {
    let safe = max(0, seconds)
    let hours = safe / 3600
    let minutes = (safe % 3600) / 60
    let secs = safe % 60
    return String(format: "%02d:%02d:%02d", hours, minutes, secs)
}

private func currencyString(cents: Int) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .currency
    formatter.locale = Locale.current
    return formatter.string(from: NSNumber(value: Double(cents) / 100.0)) ?? "-"
}

private func timeString(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "de_DE")
    formatter.timeZone = TimeZone.current
    formatter.dateFormat = "HH:mm"
    return formatter.string(from: date)
}

private func shiftRangeString(start: Date, end: Date) -> String {
    let suffix = Calendar.current.isDate(start, inSameDayAs: end) ? "" : " (+1)"
    return "\(timeString(start)) - \(timeString(end))\(suffix)"
}

private func shiftArrowRangeString(start: Date, end: Date) -> String {
    let suffix = Calendar.current.isDate(start, inSameDayAs: end) ? "" : " +1"
    return "\(timeString(start)) -> \(timeString(end))\(suffix)"
}

private func endTimeString(start: Date?, end: Date?, fallback: Date) -> String {
    guard let start, let end else {
        return timeString(end ?? fallback)
    }
    let suffix = Calendar.current.isDate(start, inSameDayAs: end) ? "" : " +1"
    return "\(timeString(end))\(suffix)"
}

private func nextShiftText(start: Date?, workedSeconds: Int, completedPayCents: Int) -> String {
    let payText = currencyString(cents: completedPayCents)
    let workedText = workedHoursSummaryString(from: workedSeconds)

    guard let start else {
        return "Heute hast du \(payText) mit \(workedText) erarbeitet. Die nächste Schicht ist noch nicht geplant."
    }

    if Calendar.current.isDate(start, inSameDayAs: .now) {
        return "Heute hast du \(payText) mit \(workedText) erarbeitet. Die nächste Schicht ist um \(timeString(start))."
    }

    let dayLabel = nextShiftDayLabel(start) ?? nextShiftAbsoluteWeekdayDateString(start)
    return "Heute hast du \(payText) mit \(workedText) erarbeitet. Die nächste Schicht ist \(dayLabel) um \(timeString(start))."
}

private func workedHoursSummaryString(from seconds: Int) -> String {
    let safe = max(0, seconds)
    let hours = safe / 3600
    let minutes = (safe % 3600) / 60
    return "\(hours):\(String(format: "%02d", minutes))h"
}

private func compactHourDurationString(from seconds: Int) -> String {
    let safe = max(0, seconds)
    let hours = safe / 3600
    let minutes = (safe % 3600) / 60
    return "\(hours):\(String(format: "%02d", minutes)) h"
}

private func compactPauseString(from seconds: Int) -> String {
    let minutes = max(0, seconds) / 60
    return minutes > 0 ? "\(minutes) min" : "—"
}

private func nextShiftRelativeDurationString(_ date: Date, now: Date = .now) -> String {
    guard date > now else { return "jetzt" }

    let components = Calendar.current.dateComponents([.day, .hour, .minute], from: now, to: date)
    let days = max(0, components.day ?? 0)
    let hours = max(0, components.hour ?? 0)
    let minutes = max(0, components.minute ?? 0)

    if days > 0 {
        let dayUnit = days == 1 ? "Tag" : "Tagen"
        return hours > 0 ? "in \(days) \(dayUnit), \(hours) Std." : "in \(days) \(dayUnit)"
    }
    if hours > 0 {
        return minutes > 0 ? "in \(hours) Std. \(minutes) Min." : "in \(hours) Std."
    }
    return "in \(max(1, minutes)) Min."
}

private func endTimeWithUnitString(start: Date?, end: Date?, fallback: Date) -> String {
    let resolvedEnd = end ?? fallback
    guard let start else { return "\(timeString(resolvedEnd))" }
    let nextDaySuffix = Calendar.current.isDate(start, inSameDayAs: resolvedEnd) ? "" : " +1"
    return "\(timeString(resolvedEnd)) \(nextDaySuffix)"
}

private func nextShiftDateString(_ date: Date) -> String {
    return nextShiftAbsoluteWeekdayDateString(date)
}

private func nextShiftDayLabel(_ date: Date, now: Date = .now) -> String? {
    let calendar = Calendar.current
    if calendar.isDate(date, inSameDayAs: now) {
        return "Heute"
    }

    guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) else {
        return nil
    }

    if calendar.isDate(date, inSameDayAs: tomorrow) {
        return "Morgen"
    }

    return nil
}

private func nextShiftAbsoluteWeekdayDateString(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "de_DE")
    formatter.timeZone = TimeZone.current
    formatter.dateFormat = "EEEE, dd.MM.yyyy"
    return formatter.string(from: date)
}

private func fullWeekdayMonthDateString(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "de_DE")
    formatter.timeZone = TimeZone.current
    formatter.dateFormat = "EEEE, d. MMMM"
    return formatter.string(from: date)
}

private func nextShiftShortWeekdayDateString(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "de_DE")
    formatter.timeZone = TimeZone.current
    formatter.dateFormat = "EEE, dd.MM."
    return formatter.string(from: date)
}

private func nextShiftAbsoluteDateString(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "de_DE")
    formatter.timeZone = TimeZone.current
    formatter.dateFormat = "dd.MM."
    return formatter.string(from: date)
}
