import SwiftUI

/// The selected day at the bottom of the month. It follows the selection and a
/// running swipe on its own.
struct CalendarDayCard<DayMenu: View>: View {
    static var height: CGFloat { 134 }

    let month: Date
    let pagerState: MonthPagerState
    let selection: CalendarDaySelectionState
    let palette: CalendarPalette
    let showsTipsOnly: Bool
    let nextShiftStart: (Date) -> Date?
    let day: (Date) -> CalendarDayModel
    let defaultDay: (Date) -> Date
    let onOpen: (Date) -> Void
    let onEdit: (Date) -> Void
    @ViewBuilder let dayMenu: (CalendarDayModel) -> DayMenu

    var body: some View {
        let shown = pagerState.visibleMonth ?? month
        let model = day(selection.resolvedDay(in: shown, default: defaultDay(shown)))

        // Countdown and progress change with the clock, not with the tab.
        TimelineView(.everyMinute) { context in
            // The first tick is the start of the current minute.
            card(model, now: max(context.date, Date()))
        }
    }

    private func card(_ model: CalendarDayModel, now: Date) -> some View {
        let type = model.type ?? (model.isHoliday ? .holiday : nil)
        let tone = palette.tone(for: type)
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        let countdown = model.countdownText(nextShiftStart: nextShiftStart(now), now: now)

        return Button {
            onOpen(model.date)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    if let type {
                        Image(systemName: type.icon)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(tone.text)
                    }
                    Text(dateText(model.date, now: now))
                        .payScopeText(15, .semibold, relativeTo: .subheadline)
                    if model.issue != nil {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(model.issue == .error ? .red : .orange)
                    }
                    Spacer(minLength: 8)
                    if let countdown {
                        Text(countdown)
                            .payScopeText(17, .bold, relativeTo: .headline)
                            .payScopeNumericTransition(value: countdown)
                    }
                }
                .frame(height: 24)

                times(model, tone: tone, now: now)
                    .frame(maxHeight: .infinity)

                details(model, tone: tone)
                    .payScopeText(16, .semibold, relativeTo: .body)
                    .padding(.trailing, 56)
                    .frame(height: 44)
            }
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(.primary)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: Self.height)
            .background(type == nil ? .clear : tone.tint, in: shape)
            .background(palette.card, in: shape)
            .contentShape(shape)
            .contentShape(.contextMenuPreview, shape)
        }
        .buttonStyle(PayScopePressButtonStyle(pressedScale: 0.98))
        .contextMenu { dayMenu(model) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([model.accessibilityText, countdown].compactMap(\.self).joined(separator: ", "))
        .accessibilityHint("Bearbeiten")
        .accessibilityAddTraits(.isButton)
        .overlay(alignment: .bottomTrailing) {
            Button {
                onEdit(model.date)
            } label: {
                Image(systemName: model.hasEntry ? "pencil" : "plus")
                    .payScopeRoundIcon(fill: model.hasEntry || model.isHoliday ? palette.card : .payScopeField)
            }
            .buttonStyle(PayScopePressButtonStyle(pressedScale: 0.9))
            .accessibilityLabel(model.hasEntry ? "Schicht bearbeiten" : "Schicht eintragen")
            .padding(.trailing, 16)
            .padding(.bottom, 10)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    // MARK: Times

    @ViewBuilder
    private func times(_ model: CalendarDayModel, tone: CalendarPalette.Tone, now: Date) -> some View {
        if let start = model.start, let end = model.end, model.hourRange != nil {
            HStack(spacing: 12) {
                time(start)
                progressBar(
                    model.progress(at: now),
                    text: CalendarText.hours(Int(end.timeIntervalSince(start))) + " h",
                    tone: tone
                )
                time(end)
            }
        } else {
            Text(model.hasEntry ? CalendarText.hours(model.paidSeconds) + " h" : model.isHoliday ? "Feiertag" : "Frei")
                .payScopeText(26, .bold, relativeTo: .title)
        }
    }

    private func time(_ date: Date) -> some View {
        Text(CalendarText.time(date))
            .payScopeText(26, .bold, relativeTo: .title)
            .payScopeNumericTransition(value: CalendarText.time(date))
            .fixedSize()
    }

    /// The label changes its colour where the filled part covers it.
    private func progressBar(_ progress: Double, text: String, tone: CalendarPalette.Tone) -> some View {
        let label = Text(text)
            .payScopeText(14, .semibold, relativeTo: .subheadline)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        return ZStack {
            tone.fill.opacity(0.28)
            label
            label
                .foregroundStyle(tone.onFill)
                .background(tone.fill)
                .mask {
                    GeometryReader { proxy in
                        Rectangle().frame(width: proxy.size.width * progress)
                    }
                }
        }
        .frame(height: 26)
        .clipShape(Capsule())
    }

    // MARK: Details

    @ViewBuilder
    private func details(_ model: CalendarDayModel, tone: CalendarPalette.Tone) -> some View {
        if showsTipsOnly || !model.hasEntry {
            if model.tipCents > 0 {
                detail("eurosign.circle.fill", "\(CalendarText.euro(model.tipCents)) Trinkgeld", tone: tone)
            } else {
                Text(showsTipsOnly ? "Kein Trinkgeld eingetragen" : "Keine Schicht eingetragen")
                    .fontWeight(.regular)
            }
        } else {
            HStack(spacing: 18) {
                if model.hourRange != nil {
                    let pause = max(0, model.presenceSeconds - model.paidSeconds) / 60
                    detail("cup.and.saucer.fill", "\(pause) min", tone: tone)
                } else if let type = model.type {
                    Text(type.label)
                }
                detail("eurosign.circle.fill", CalendarText.euro(model.payCents), tone: tone)
            }
        }
    }

    private func detail(_ icon: String, _ text: String, tone: CalendarPalette.Tone) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .foregroundStyle(tone.text)
            Text(text)
                .payScopeNumericTransition(value: text)
        }
    }

    private func dateText(_ date: Date, now: Date) -> String {
        let calendar = Calendar.current
        let text = date.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "de_DE")))
        if calendar.isDate(date, inSameDayAs: now) { return "Heute, \(text)" }
        if calendar.isDate(date, inSameDayAs: now.addingDays(1)) { return "Morgen, \(text)" }
        return "\(CalendarText.weekdays[CalendarWeekModel.column(of: date)]), \(text)"
    }
}
