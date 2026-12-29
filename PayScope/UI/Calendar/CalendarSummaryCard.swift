import SwiftUI

/// Hours and earnings of the visible period, always in the same two halves.
struct CalendarSummaryCard<HoursPopover: View, MoneyPopover: View>: View {
    static var height: CGFloat { 76 }

    let totals: CalendarPeriodTotals
    let earningsTitle: String
    let showsTips: Bool
    let accent: Color
    /// Details exist for the whole month only.
    let hasDetails: Bool
    @Binding var showsHours: Bool
    @Binding var showsMoney: Bool
    @ViewBuilder let hoursPopover: () -> HoursPopover
    @ViewBuilder let moneyPopover: () -> MoneyPopover

    var body: some View {
        HStack(spacing: 0) {
            half(
                title: "Stunden",
                value: CalendarText.hours(totals.seconds) + " h",
                detail: totals.shiftCount == 1 ? "1 Schicht" : "\(totals.shiftCount) Schichten",
                isPresented: $showsHours,
                popover: hoursPopover
            )

            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 1, height: 46)

            half(
                title: earningsTitle,
                value: CalendarText.euro(totals.totalCents),
                detail: !showsTips ? "aus deinen Schichten"
                    : totals.tipCents > 0 ? "davon \(CalendarText.euro(totals.tipCents)) Trinkgeld" : "ohne Trinkgeld",
                isPresented: $showsMoney,
                popover: moneyPopover
            )
        }
        .frame(minHeight: Self.height)
        .fixedSize(horizontal: false, vertical: true)
        .payScopeNativeGlass(
            accent: accent,
            in: RoundedRectangle(cornerRadius: 24, style: .continuous),
            tintOpacity: 0.05,
            shadowOpacity: 0.06,
            isInteractive: hasDetails
        )
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func half<Popover: View>(
        title: String,
        value: String,
        detail: String,
        isPresented: Binding<Bool>,
        @ViewBuilder popover: @escaping () -> Popover
    ) -> some View {
        Button {
            isPresented.wrappedValue = true
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .payScopeFont(size: 12, weight: .semibold, relativeTo: .caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .payScopeFont(size: 21, weight: .heavy, relativeTo: .title3)
                    .foregroundStyle(.primary)
                    .payScopeNumericTransition(value: value)
                Text(detail)
                    .payScopeFont(size: 12, weight: .semibold, relativeTo: .caption)
                    .foregroundStyle(.secondary)
                    .payScopeNumericTransition(value: detail)
            }
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.leading, 18)
            .padding(.trailing, 8)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PayScopePressButtonStyle(pressedScale: 0.98))
        .allowsHitTesting(hasDetails)
        .popover(isPresented: isPresented, arrowEdge: .bottom) {
            popover()
                .presentationCompactAdaptation(.popover)
        }
        .accessibilityElement(children: .combine)
        .accessibilityRemoveTraits(hasDetails ? [] : .isButton)
    }
}

/// What the day cells show, as one flat list. The toolbar button morphs into it.
struct CalendarContentMenu: View {
    private struct Option: Identifiable {
        let title: String
        let icon: String
        let mode: CalendarCellDisplayMode
        var breakMode: CalendarHoursBreakMode?

        var id: String { title }
    }

    let mode: CalendarCellDisplayMode
    let breakMode: CalendarHoursBreakMode
    let hoursOnly: Bool
    let onSelect: (CalendarCellDisplayMode, CalendarHoursBreakMode?) -> Void

    private static let options = [
        Option(title: "Icon", icon: "circle.grid.2x2", mode: .dot),
        Option(title: "Stunden ohne Pause", icon: "clock", mode: .hours, breakMode: .withoutBreak),
        Option(title: "Stunden mit Pause", icon: "clock.badge.checkmark", mode: .hours, breakMode: .withBreak),
        Option(title: "Startzeit", icon: "play.circle", mode: .startTime),
        Option(title: "Endzeit", icon: "stop.circle", mode: .endTime),
        Option(title: "Start und Ende", icon: "arrow.up.arrow.down.circle", mode: .startAndEndTime)
    ]

    var body: some View {
        Menu {
            Picker("Anzeige", selection: selection) {
                ForEach(options) { option in
                    Label(option.title, systemImage: option.icon).tag(option.id)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Image(systemName: current.icon)
                .fontWeight(.semibold)
        }
        .accessibilityLabel("Kalenderanzeige")
        .accessibilityValue(current.title)
    }

    private var options: [Option] {
        hoursOnly ? Self.options.filter { $0.mode == .hours } : Self.options
    }

    private var current: Option {
        options.first { $0.mode == mode && ($0.breakMode == nil || $0.breakMode == breakMode) }
            ?? options.first { $0.breakMode == breakMode }
            ?? options[0]
    }

    private var selection: Binding<String> {
        Binding(
            get: { current.id },
            set: { id in
                guard let option = options.first(where: { $0.id == id }) else { return }
                onSelect(option.mode, option.breakMode)
            }
        )
    }
}
