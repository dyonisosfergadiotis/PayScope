#if DEBUG
import SwiftUI

// MARK: - Mockup: balancierter Kalender-Header
//
// Reines Preview-Mockup, keine Abhängigkeiten zu CalendarTabView.
// Zwei Varianten zum Vergleichen:
//   A) Titel links, Navigation als Glas-Kapsel rechts (Empfehlung)
//   B) Titel zentriert, Pfeile symmetrisch links/rechts
//
// Gemeinsame Änderungen gegenüber heute:
//   • Monat + Jahr in EINER Zeile ("Dezember 2026"), kleiner (28pt statt 36pt)
//   • sichtbare ‹ › Buttons statt nur Swipe, doppelter Kalender-Kreis fällt weg
//   • "Heute"-Button erscheint nur, wenn man nicht im aktuellen Monat ist
//   • Toolbar ausbalanciert: links Anzeige-Menü, rechts Ansicht + Trinkgeld als Gruppe
//   • Richtungsabhängige Animation von Titel und Grid beim Monatswechsel

private enum MockHeaderStyle: String, CaseIterable, Identifiable {
    case trailingControls = "A"
    case centered = "B"
    var id: String { rawValue }
}

private struct CalendarHeaderMockup: View {
    @State var style: MockHeaderStyle
    var showsInlineSummary = true
    @State private var month: Date = Calendar.mock.startOfMonth(for: .now)
    @State private var direction: Int = 1   // +1 vorwärts, -1 zurück
    @State private var showPicker = false

    private let accent = Color.teal

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                header
                    .padding(.horizontal, 4)

                weekdayRow

                MockMonthGrid(month: month, accent: accent)
                    .id(month)
                    .transition(.asymmetric(
                        insertion: .move(edge: direction > 0 ? .trailing : .leading).combined(with: .opacity),
                        removal: .move(edge: direction > 0 ? .leading : .trailing).combined(with: .opacity)
                    ))
                    .frame(maxHeight: .infinity, alignment: .top)
                    .clipped()
                    .gesture(
                        DragGesture(minimumDistance: 40).onEnded { value in
                            guard abs(value.translation.width) > abs(value.translation.height) * 1.5,
                                  abs(value.translation.width) > 80 else { return }
                            shift(value.translation.width < 0 ? 1 : -1)
                        }
                    )
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .safeAreaInset(edge: .bottom, spacing: 0) { if showsInlineSummary { bottomBar } }
            .background(
                LinearGradient(colors: [accent.opacity(0.12), .clear], startPoint: .top, endPoint: .center)
                    .ignoresSafeArea()
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .sheet(isPresented: $showPicker) {
                Text("MonthYearPickerSheet (unverändert)")
                    .presentationDetents([.height(300)])
            }
        }
        .sensoryFeedback(.selection, trigger: month)
    }

    // MARK: Header

    @ViewBuilder
    private var header: some View {
        switch style {
        case .trailingControls: headerA
        case .centered: headerB
        }
    }

    /// Variante A: Titel links, Navigation rechts in einer Glas-Kapsel.
    private var headerA: some View {
        HStack(alignment: .center, spacing: 12) {
            titleButton(alignment: .leading)

            Spacer(minLength: 8)

            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    if !isCurrentMonth {
                        Button("Heute") { jumpToToday() }
                            .font(.system(.subheadline, design: .rounded).weight(.semibold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 14)
                            .frame(height: 40)
                            .glassEffect(.regular.interactive(), in: .capsule)
                            .transition(.scale(scale: 0.8).combined(with: .opacity))
                    }

                    HStack(spacing: 0) {
                        navButton("chevron.left") { shift(-1) }
                        Divider().frame(height: 18)
                        navButton("chevron.right") { shift(1) }
                    }
                    .glassEffect(.regular.interactive(), in: .capsule)
                }
            }
        }
        .frame(height: 48)
        .animation(.snappy, value: isCurrentMonth)
    }

    /// Variante B: Titel zentriert, Pfeile symmetrisch.
    private var headerB: some View {
        HStack(spacing: 0) {
            navButton("chevron.left") { shift(-1) }
                .glassEffect(.regular.interactive(), in: .circle)

            Spacer(minLength: 8)

            VStack(spacing: 2) {
                titleButton(alignment: .center)

                Button("Zurück zu heute") { jumpToToday() }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                    .opacity(isCurrentMonth ? 0 : 1)
                    .disabled(isCurrentMonth)
            }

            Spacer(minLength: 8)

            navButton("chevron.right") { shift(1) }
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .frame(height: 58)
        .animation(.snappy, value: isCurrentMonth)
    }

    private func titleButton(alignment: HorizontalAlignment) -> some View {
        Button { showPicker = true } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(monthName)
                    .foregroundStyle(.primary)
                Text(yearString)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.tertiary)
            }
            .font(.system(size: 28, weight: .bold, design: .rounded))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .contentTransition(.numericText(countsDown: direction < 0))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Monat und Jahr auswählen")
        .accessibilityValue("\(monthName) \(yearString)")
    }

    private func navButton(_ systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 44, height: 40)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(systemName == "chevron.left" ? "Vorheriger Monat" : "Nächster Monat")
    }

    // MARK: Weekdays

    private var weekdayRow: some View {
        HStack(spacing: 0) {
            ForEach(Array(["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"].enumerated()), id: \.offset) { index, day in
                Text(day)
                    .font(.caption2.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(index >= 5 ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
                    .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: Toolbar (ausbalanciert)

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                Button("Punkt", systemImage: "circle.fill") {}
                Button("Stunden", systemImage: "clock") {}
                Button("Lohn", systemImage: "eurosign") {}
            } label: {
                Image(systemName: "square.grid.2x2")
            }
        }

        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {} label: { Image(systemName: "chart.bar.yaxis") }
            Button {} label: { Image(systemName: "eurosign.circle") }
        }
    }

    // MARK: Bottom bar (wie bisher, nur symmetrisch)

    private var bottomBar: some View {
        HStack {
            Label("142:30 h", systemImage: "clock")
                .padding(.horizontal, 12).padding(.vertical, 7)
                .glassEffect(.regular.interactive(), in: .capsule)
            Spacer()
            Label("2.184,50 €", systemImage: "eurosign.circle.fill")
                .padding(.horizontal, 12).padding(.vertical, 7)
                .glassEffect(.regular.tint(accent.opacity(0.15)).interactive(), in: .capsule)
        }
        .font(.system(.subheadline, design: .rounded).weight(.bold))
        .monospacedDigit()
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    // MARK: Logic

    private var isCurrentMonth: Bool {
        Calendar.mock.isDate(month, equalTo: .now, toGranularity: .month)
    }

    private var monthName: String {
        month.formatted(.dateTime.month(.wide).locale(Locale(identifier: "de_DE")))
    }

    private var yearString: String {
        String(Calendar.mock.component(.year, from: month))
    }

    private func shift(_ delta: Int) {
        guard let target = Calendar.mock.date(byAdding: .month, value: delta, to: month) else { return }
        direction = delta
        withAnimation(.snappy(duration: 0.32)) { month = target }
    }

    private func jumpToToday() {
        let today = Calendar.mock.startOfMonth(for: .now)
        direction = today > month ? 1 : -1
        withAnimation(.snappy(duration: 0.32)) { month = today }
    }
}

// MARK: - Mock grid

private struct MockMonthGrid: View {
    let month: Date
    let accent: Color

    var body: some View {
        let days = Calendar.mock.gridDays(for: month)
        let rows = days.count / 7

        GeometryReader { geo in
            let spacing: CGFloat = 6
            let height = (geo.size.height - spacing * CGFloat(rows - 1)) / CGFloat(rows)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: spacing), count: 7), spacing: spacing) {
                ForEach(days, id: \.self) { day in
                    cell(day, height: max(44, height))
                }
            }
        }
    }

    private func cell(_ day: Date, height: CGFloat) -> some View {
        let cal = Calendar.mock
        let inMonth = cal.isDate(day, equalTo: month, toGranularity: .month)
        let isToday = cal.isDateInToday(day)
        let dayNumber = cal.component(.day, from: day)
        let hasShift = inMonth && (dayNumber * 7 + cal.component(.month, from: day)) % 3 != 0
            && cal.component(.weekday, from: day) != 1

        return VStack(spacing: 4) {
            Text("\(dayNumber)")
                .font(.system(.callout, design: .rounded).weight(isToday ? .bold : .medium))
                .foregroundStyle(isToday ? Color.white : (inMonth ? Color.primary : Color.secondary.opacity(0.5)))
                .frame(width: 28, height: 28)
                .background { if isToday { Circle().fill(accent) } }

            Circle()
                .fill(accent)
                .frame(width: 6, height: 6)
                .opacity(hasShift ? 1 : 0)
        }
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .top)
        .padding(.top, 6)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(inMonth ? Color.primary.opacity(0.04) : .clear)
        )
    }
}

// MARK: - Helpers

private extension Calendar {
    static var mock: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        cal.locale = Locale(identifier: "de_DE")
        return cal
    }

    func startOfMonth(for date: Date) -> Date {
        self.date(from: dateComponents([.year, .month], from: date)) ?? date
    }

    func gridDays(for month: Date) -> [Date] {
        let start = startOfMonth(for: month)
        let range = self.range(of: .day, in: .month, for: start) ?? 1..<31
        let leading = (component(.weekday, from: start) - firstWeekday + 7) % 7
        let total = Int(ceil(Double(leading + range.count) / 7.0)) * 7
        return (0..<total).compactMap { date(byAdding: .day, value: $0 - leading, to: start) }
    }
}

#Preview("A – Titel links, Nav rechts") {
    CalendarHeaderMockup(style: .trailingControls)
}

#Preview("B – Zentriert") {
    CalendarHeaderMockup(style: .centered)
}
#endif
