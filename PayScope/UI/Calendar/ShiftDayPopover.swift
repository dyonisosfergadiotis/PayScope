import SwiftUI

/// Everything the popover shows about a day, worked out once per presentation.
struct ShiftDayDetails {
    struct Status {
        let title: String
        let text: String
        let isError: Bool

        var icon: String { isError ? "xmark.octagon.fill" : "exclamationmark.triangle.fill" }
        var tint: Color { isError ? .red : .orange }
    }

    let date: Date
    let type: DayType?
    var start: Date?
    var end: Date?
    var paidSeconds = 0
    var breakSeconds = 0
    var payCents = 0
    var tipCents = 0
    var status: Status?

    init(
        date: Date,
        entry: DayEntry?,
        entries: [DayEntry],
        tipCents: Int,
        settings: Settings,
        payShare: Double
    ) {
        self.date = date.startOfDayLocal()
        self.type = entry?.type
        self.tipCents = tipCents
        guard let entry else { return }

        let result = CalculationService().dayComputation(for: entry, allEntries: entries, settings: settings)
        paidSeconds = max(0, result.valueSecondsOrZero)
        payCents = Int((Double(result.valueCentsOrZero) * payShare).rounded())
        breakSeconds = max(0, entry.breakSeconds ?? 0)
        if let start = entry.shiftStart, let end = entry.shiftEnd, end > start,
           entry.type == .work || entry.type == .manual {
            self.start = start
            self.end = end
            // Automatic minimum breaks are not part of the entry itself.
            if paidSeconds > 0 {
                breakSeconds = max(breakSeconds, Int(end.timeIntervalSince(start)) - paidSeconds)
            }
        }
        status = Self.status(for: result)
    }

    var presenceSeconds: Int? {
        guard let start, let end else { return nil }
        return Int(end.timeIntervalSince(start))
    }

    var endsOnNextDay: Bool {
        guard let start, let end else { return false }
        return !Calendar.current.isDate(start, inSameDayAs: end)
    }

    /// Vacation, holiday and sick days are credited, the rest was entered.
    var hoursLabel: String { type == .work || type == .manual ? "Stunden" : "Gutschrift" }

    var dateText: String {
        date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).locale(Locale(identifier: "de_DE")))
    }

    var breakText: String {
        let minutes = breakSeconds / 60
        return minutes < 60 ? "\(minutes) min" : CalendarText.hours(breakSeconds) + " h"
    }

    func shareText(payLabel: String) -> String {
        var lines = ["\(type?.label ?? "Keine Schicht") - \(PayScopeFormatters.day.string(from: date))"]
        if type != nil {
            if let start, let end {
                lines.append("Start: \(PayScopeFormatters.time.string(from: start))")
                lines.append("Ende: \(PayScopeFormatters.time.string(from: end))\(endsOnNextDay ? " am Folgetag" : "")")
                lines.append("Arbeitszeit: \(CalendarText.hours(paidSeconds)) h")
                lines.append("Pause: \(breakText)")
            } else {
                lines.append("\(hoursLabel): \(CalendarText.hours(paidSeconds)) h")
            }
            lines.append("\(payLabel): \(PayScopeFormatters.currencyString(cents: payCents))")
        }
        if tipCents > 0 { lines.append("Trinkgeld: \(PayScopeFormatters.currencyString(cents: tipCents))") }
        if let status { lines.append("\(status.title): \(status.text)") }
        return lines.joined(separator: "\n")
    }

    private static func status(for result: ComputationResult) -> Status? {
        switch result {
        case .ok:
            return nil
        case let .warning(_, _, message):
            return Status(title: "Hinweis", text: localized(message), isError: false)
        case let .error(message, dates):
            let shown = dates.prefix(3).map { PayScopeFormatters.day.string(from: $0) }.joined(separator: ", ")
            let more = dates.count > 3 ? " und \(dates.count - 3) weitere" : ""
            let text = localized(message) + (dates.isEmpty ? "" : " Referenzen: \(shown)\(more).")
            return Status(title: "Fehlt", text: text, isError: true)
        }
    }

    private static func localized(_ message: String) -> String {
        if message.contains("Not enough history") { return "Nicht genug Verlauf für die Berechnung." }
        if message.contains("All") && message.contains("lookback values are 0") { return "Alle Referenzwerte sind 0." }
        if message.contains("Reference day has invalid data") { return "Ein Referenztag enthält ungültige Daten." }
        return message
    }
}

/// Popover of a calendar day: times or credit in the tinted head, details below.
struct ShiftDayPopover: View {
    private struct SharePayload: Identifiable {
        let id = UUID()
        let items: [Any]
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var displayScale

    static let width: CGFloat = 320

    let details: ShiftDayDetails
    let settings: Settings
    let payLabel: String
    let onEditTip: (Date) -> Void
    let onDeleteTip: (Date) -> Void
    let onEdit: (Date) -> Void
    let onDelete: (Date) -> Void

    @State private var showDeleteConfirm = false
    @State private var showDeleteTipConfirm = false
    @State private var sharePayload: SharePayload?

    var body: some View {
        content(includesActions: true)
            .presentationBackground(Color.payScopeCard)
            .alert("Tag löschen?", isPresented: $showDeleteConfirm) {
                Button("Löschen", role: .destructive) { onDelete(details.date) }
                Button("Abbrechen", role: .cancel) { }
            } message: {
                Text("Dieser Tageseintrag wird gelöscht.")
            }
            .alert("Trinkgeld löschen?", isPresented: $showDeleteTipConfirm) {
                Button("Löschen", role: .destructive) { onDeleteTip(details.date) }
                Button("Abbrechen", role: .cancel) { }
            } message: {
                Text("Das Trinkgeld für diesen Tag wird gelöscht.")
            }
            .sheet(item: $sharePayload) { payload in
                ShareSheet(items: payload.items)
                    .presentationBackground(Color.clear)
            }
    }

    func content(includesActions: Bool) -> some View {
        let palette = CalendarPalette(settings: settings, colorScheme: colorScheme, contrast: contrast)
        let tone = details.type.map(palette.tone(for:))

        return VStack(spacing: 0) {
            head(tone: tone)
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 14)
                .background(tone?.tint ?? Color.payScopeField.opacity(0.6))

            VStack(alignment: .leading, spacing: 14) {
                if details.type != nil { infos(palette: palette, includesActions: includesActions) }
                if let status = details.status { statusPanel(status) }
                if includesActions { actions(palette: palette) }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
        }
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color.payScopeCard)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    // MARK: Head

    private func head(tone: CalendarPalette.Tone?) -> some View {
        let label = tone?.text ?? .secondary

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: details.type?.icon ?? "calendar")
                    .font(.system(size: 16, weight: .semibold))
                Text(details.type?.label ?? "Keine Schicht")
                    .payScopeText(16, .semibold)
                Spacer(minLength: 8)
                Text(details.dateText)
                    .payScopeText(15, relativeTo: .subheadline)
                    .foregroundStyle(Color.primary)
            }
            .foregroundStyle(label)
            .lineLimit(1)

            if let start = details.start, let end = details.end, let presence = details.presenceSeconds {
                HStack(alignment: .bottom, spacing: 10) {
                    headValue("Start", CalendarText.time(start), label: label)
                    VStack(spacing: 3) {
                        Text(CalendarText.hours(presence) + " h")
                            .payScopeText(15, .semibold, relativeTo: .subheadline)
                            .monospacedDigit()
                            .fixedSize()
                        Capsule()
                            .fill(tone?.fill ?? .secondary)
                            .frame(height: 4)
                    }
                    .padding(.bottom, 9)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Anwesend \(CalendarText.hours(presence)) Stunden")
                    headValue(details.endsOnNextDay ? "Ende am Folgetag" : "Ende", CalendarText.time(end), label: label, isTrailing: true)
                }
            } else if details.type != nil {
                HStack(alignment: .bottom, spacing: 10) {
                    headValue(details.hoursLabel, CalendarText.hours(details.paidSeconds) + " h", label: label)
                    Spacer(minLength: 0)
                    headValue(payLabel, PayScopeFormatters.currencyString(cents: details.payCents), label: label, isTrailing: true)
                }
            } else if details.tipCents > 0 {
                headValue("Trinkgeld", PayScopeFormatters.currencyString(cents: details.tipCents), label: label)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func headValue(_ title: String, _ value: String, label: Color, isTrailing: Bool = false) -> some View {
        VStack(alignment: isTrailing ? .trailing : .leading, spacing: 0) {
            Text(title)
                .payScopeText(13, .semibold, relativeTo: .footnote)
                .foregroundStyle(label)
                .fixedSize()
            Text(value)
                .payScopeText(32, .bold, relativeTo: .title)
                .monospacedDigit()
                .minimumScaleFactor(0.6)
                // Shrunk digits keep the same line as the ones next to them.
                .frame(height: 40)
        }
        .lineLimit(1)
        // A long label must not push the digits off their edge.
        .frame(maxWidth: details.start == nil ? nil : 104, alignment: isTrailing ? .trailing : .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: Details

    @ViewBuilder
    private func infos(palette: CalendarPalette, includesActions: Bool) -> some View {
        let showsTips = details.tipCents > 0 || (includesActions && settings.effectiveShowTipsButton)

        if details.start != nil {
            HStack(alignment: .top, spacing: 8) {
                info("Arbeitszeit", CalendarText.hours(details.paidSeconds) + " h")
                info("Pause", details.breakText)
                info(payLabel, PayScopeFormatters.currencyString(cents: details.payCents))
            }
            if showsTips { Divider() }
        }

        if showsTips {
            Button {
                onEditTip(details.date)
            } label: {
                HStack {
                    Text("Trinkgeld")
                        .payScopeText(16)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text(details.tipCents > 0 ? PayScopeFormatters.currencyString(cents: details.tipCents) : "Eintragen")
                        .payScopeText(17, .semibold)
                        .monospacedDigit()
                        .foregroundStyle(details.tipCents > 0 ? Color.primary : palette.accent.text)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PayScopePressButtonStyle(pressedScale: 1, pressedOpacity: 0.5))
            // The tap target is taller than the line itself.
            .padding(.vertical, -11)
            .accessibilityHint(details.tipCents > 0 ? "Bearbeiten" : "")
        }
    }

    private func info(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .payScopeText(13, relativeTo: .footnote)
                .foregroundStyle(.secondary)
            Text(value)
                .payScopeText(17, .semibold)
                .monospacedDigit()
                .minimumScaleFactor(0.7)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func statusPanel(_ status: ShiftDayDetails.Status) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(status.title, systemImage: status.icon)
                .payScopeText(15, .semibold, relativeTo: .subheadline)
                .foregroundStyle(status.tint.mix(with: colorScheme == .dark ? .white : .black, by: 0.25))
            Text(status.text)
                .payScopeText(14, relativeTo: .subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(status.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: Actions

    private func actions(palette: CalendarPalette) -> some View {
        HStack(spacing: 8) {
            Button {
                onEdit(details.date)
            } label: {
                Label(details.type == nil ? "Schicht" : "Bearbeiten", systemImage: details.type == nil ? "plus" : "pencil")
                    .payScopeText(17, .semibold)
                    .foregroundStyle(palette.accent.onFill)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(palette.accent.fill, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(PayScopePressButtonStyle(pressedScale: 0.97))
            .accessibilityLabel(details.type == nil ? "Schicht hinzufügen" : "Bearbeiten")

            if details.type != nil {
                Menu {
                    Button("Als Text", systemImage: "text.alignleft") {
                        sharePayload = SharePayload(items: [details.shareText(payLabel: payLabel)])
                    }
                    Button("Als Bild", systemImage: "photo") {
                        sharePayload = SharePayload(items: [renderedImage() ?? details.shareText(payLabel: payLabel)])
                    }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .payScopeRoundIcon(fill: .payScopeField)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Teilen")

                iconButton("trash", label: "Tag löschen", foreground: .red) { showDeleteConfirm = true }
            } else if details.tipCents > 0 {
                iconButton("pencil", label: "Trinkgeld bearbeiten") { onEditTip(details.date) }
                iconButton("trash", label: "Trinkgeld löschen", foreground: .red) { showDeleteTipConfirm = true }
            } else if settings.effectiveShowTipsButton {
                iconButton("eurosign", label: "Trinkgeld hinzufügen") { onEditTip(details.date) }
            }
        }
    }

    private func iconButton(
        _ icon: String,
        label: String,
        foreground: Color = .primary,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .payScopeRoundIcon(fill: .payScopeField, foreground: foreground)
        }
        .buttonStyle(PayScopePressButtonStyle(pressedScale: 0.92))
        .accessibilityLabel(label)
    }

    private func renderedImage() -> UIImage? {
        let renderer = ImageRenderer(
            content: content(includesActions: false)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .environment(\.colorScheme, colorScheme)
        )
        renderer.scale = displayScale
        return renderer.uiImage
    }
}
