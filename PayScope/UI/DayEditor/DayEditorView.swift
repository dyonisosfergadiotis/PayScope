import SwiftUI

struct DayEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @EnvironmentObject private var cloudKitService: CloudKitService
    private let localStore = LocalDayEntryStore.shared

    @State private var allEntries: [DayEntry] = []
    @State private var localEntries: [DayEntry] = []
    @State private var entryCache = DayEditorEntryCache()
    @State private var netWageConfigs: [NetWageMonthConfig] = []
    @State private var holidayDays: [HolidayCalendarDay] = []

    let date: Date
    @Bindable var settings: Settings
    var onDaySaved: ((Date, DayEntry?) -> Void)? = nil
    private let previewEntry: DayEntry?
    private let seededComputation: ComputationResult?
    private let seededEntries: [DayEntry]
    private let seededHolidayDays: [HolidayCalendarDay]
    private let usesSeededContext: Bool
    /// Net mode of the calendar: share of the gross pay that is left.
    private let payShare: Double

    init(
        date: Date,
        settings: Settings,
        onDaySaved: ((Date, DayEntry?) -> Void)? = nil,
        previewEntry: DayEntry? = nil,
        seededComputation: ComputationResult? = nil,
        seededEntries: [DayEntry] = [],
        seededHolidayDays: [HolidayCalendarDay] = [],
        usesSeededContext: Bool = false,
        payShare: Double = 1
    ) {
        self.date = date
        self.settings = settings
        self.onDaySaved = onDaySaved
        self.previewEntry = previewEntry
        self.seededComputation = seededComputation
        self.seededEntries = seededEntries.filter(\.isRealTrackedDay)
        self.seededHolidayDays = seededHolidayDays
        self.usesSeededContext = usesSeededContext || !seededEntries.isEmpty || !seededHolidayDays.isEmpty
        self.payShare = payShare

        _selectedDate = State(initialValue: date.startOfDayLocal())

        guard let previewEntry else { return }

        _selectedType = State(initialValue: previewEntry.type)
        _manualWorkedSeconds = State(initialValue: max(0, previewEntry.manualWorkedSeconds ?? 0))
        _creditedOverrideSeconds = State(initialValue: previewEntry.creditedOverrideSeconds.map { max(0, $0) })

        if let shiftStart = previewEntry.shiftStart {
            _startMinute = State(initialValue: Self.previewMinuteOfDay(from: shiftStart))
            _hasStartMinute = State(initialValue: true)
        }

        if let shiftEnd = previewEntry.shiftEnd {
            _endMinute = State(initialValue: Self.previewMinuteOfDay(from: shiftEnd))
            _hasEndMinute = State(initialValue: true)
        }

        if previewEntry.type == .work {
            _manualBreakOverrideMinutes = State(initialValue: max(0, previewEntry.breakSeconds ?? 0) / 60)
        }
    }

    @State private var selectedType: DayType = .work

    @State private var startMinute: Int = 0
    @State private var endMinute: Int = 0
    @State private var hasStartMinute = false
    @State private var hasEndMinute = false
    @State private var endTimeFocusRequest = 0
    @State private var manualBreakOverrideMinutes: Int?

    @State private var isApplyingLoad = false
    @State private var isDateEditorVisible = false
    /// A day whose existing entry would replace the current input; needs a decision.
    @State private var conflictingDay: Date?
    @State private var showDateConflict = false
    /// The day the current input was moved to. Loading must not replace it.
    @State private var carriedDraftDay: Date?
    @State private var selectedDate = Date().startOfDayLocal()
    @State private var manualWorkedSeconds: Int = 0
    @State private var creditedOverrideSeconds: Int?
    @State private var editingShortcutIndex: Int?
    @State private var shortcutDraftStartMinute: Int = 9 * 60
    @State private var shortcutDraftEndMinute: Int = 17 * 60
    /// What the editor showed after loading; differs from `currentDraft` only
    /// once the user has actually changed something.
    @State private var loadedDraft: DayEditorDraft?
    @State private var showDiscardConfirm = false
    @State private var showDeleteConfirm = false
    @State private var isBreakEditorVisible = false
    /// Height of everything below the top bar; the sheet is only as tall as that.
    @State private var contentHeight: CGFloat = 0
    @State private var categoryFeedbackTrigger = 0
    @State private var shortcutFeedbackTrigger = 0
    @State private var saveFeedbackTrigger = 0
    @State private var deleteFeedbackTrigger = 0

    private var settingsShortcut1: String { settings.shiftShortcut1 }
    private var settingsShortcut2: String { settings.shiftShortcut2 }
    private var settingsShortcut3: String { settings.shiftShortcut3 }
    private var settingsShortcutName1: String { settings.shiftShortcutName1 ?? "" }
    private var settingsShortcutName2: String { settings.shiftShortcutName2 ?? "" }
    private var settingsShortcutName3: String { settings.shiftShortcutName3 ?? "" }

    private let service = CalculationService()
    private static func previewMinuteOfDay(from date: Date) -> Int {
        let components = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }

    @State private var isLoading = false
    @State private var pendingLoadAfterCurrentCycle = false
    @State private var hasUnsavedUserChanges = false

    private var allEntriesEffective: [DayEntry] {
        entryCache.effectiveEntries
    }
    
    private var hasExistingEntryForSelectedDate: Bool {
        allEntriesEffective.contains { $0.isRealTrackedDay && $0.date.isSameLocalDay(as: selectedDate) }
    }

    private func dayKey(_ date: Date) -> String {
        let day = date.startOfDayLocal()
        let year = Calendar.current.component(.year, from: day)
        let month = Calendar.current.component(.month, from: day)
        let dayOfMonth = Calendar.current.component(.day, from: day)
        return String(format: "%04d-%02d-%02d", year, month, dayOfMonth)
    }

    var body: some View {
        dayEditorRoot
            .presentationBackground(Color.payScopeCard)
            .presentationDetents([.height(Self.topBarHeight + (contentHeight > 0 ? contentHeight : 480))])
            .presentationDragIndicator(.visible)
            .modifier(DiscardDraftGuard(hasChanges: hasDraftChanges))
            .sensoryFeedback(.selection, trigger: categoryFeedbackTrigger)
            .sensoryFeedback(.selection, trigger: shortcutFeedbackTrigger)
            .sensoryFeedback(.success, trigger: saveFeedbackTrigger)
            .sensoryFeedback(.warning, trigger: deleteFeedbackTrigger)
            .sheet(isPresented: isEditingShortcutBinding) {
                shortcutEditorSheet
            }
    }

    private var dayEditorRoot: some View {
        let palette = CalendarPalette(settings: settings, colorScheme: colorScheme, contrast: contrast)
        let surface = DayEditorHeadSurface(tint: palette.tone(for: selectedType).tint)

        return VStack(spacing: 0) {
            topBar(palette: palette)
                .background(surface)
            ScrollView {
                editorContent(palette: palette)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.immediately)
        }
        .background {
            // Continues the head or the card behind the content while scrolling.
            VStack(spacing: 0) {
                surface
                if showsDetails { Color.payScopeCard } else { surface }
            }
            .ignoresSafeArea()
        }
        .onTapGesture {
            // The number pad has no key of its own to close it.
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        .onAppear(perform: handleAppear)
        .onChange(of: selectedDate) { _, newValue in handleSelectedDateChange(newValue) }
        .onChange(of: selectedType) { _, _ in handleSelectedTypeChange() }
        .onChange(of: startMinute) { _, _ in handleShiftTimeChange() }
        .onChange(of: endMinute) { _, _ in handleShiftTimeChange() }
        .onChange(of: hasStartMinute) { _, _ in handleShiftTimeChange() }
        .onChange(of: hasEndMinute) { _, _ in handleShiftTimeChange() }
        .onChange(of: manualWorkedSeconds) { _, _ in markUnsavedUserChanges() }
        .onChange(of: creditedOverrideSeconds) { _, _ in markUnsavedUserChanges() }
        .onChange(of: manualBreakOverrideMinutes) { _, _ in markUnsavedUserChanges() }
        .onChange(of: entriesSignature) { _, _ in handleEntriesSignatureChange() }
        .alert("Tag löschen?", isPresented: $showDeleteConfirm) {
            Button("Löschen", role: .destructive) {
                deleteCurrentDay()
            }
            Button("Abbrechen", role: .cancel) { }
        } message: {
            Text("Dieser Tag wird dauerhaft entfernt.")
        }
        .alert("Eingaben verwerfen?", isPresented: $showDateConflict, presenting: conflictingDay) { day in
            Button("Eintrag laden", role: .destructive) {
                conflictingDay = nil
                selectedDate = day
            }
            Button("Weiter bearbeiten", role: .cancel) {
                conflictingDay = nil
            }
        } message: { day in
            Text("Für den \(PayScopeFormatters.day.string(from: day)) gibt es bereits einen Eintrag. Wenn du ihn lädst, gehen deine aktuellen Eingaben verloren.")
        }
    }

    // MARK: Layout

    private static let topBarHeight: CGFloat = 80

    /// Templates and break only exist for a shift with start and end.
    private var showsDetails: Bool {
        selectedType == .work && !isDateEditorVisible
    }

    private func editorContent(palette: CalendarPalette) -> some View {
        let tone = palette.tone(for: selectedType)

        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                if isDateEditorVisible {
                    DayEditorCalendar(selection: selectedDate, palette: palette, storedTypes: storedTypes(in:)) { day in
                        requestDateChange(to: day)
                        toggleDateEditor()
                        showDateConflict = conflictingDay != nil
                    }
                } else {
                    timeFields(tone: tone)
                    categorySlider(palette: palette)
                    if selectedType != .work { durationNote(palette: palette) }
                    resultRow(tone: tone)
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DayEditorHeadSurface(tint: tone.tint))

            if showsDetails {
                VStack(alignment: .leading, spacing: 16) {
                    templateSection(palette: palette)
                    breakSection(palette: palette)
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 14)
                .background(Color.payScopeCard)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func topBar(palette: CalendarPalette) -> some View {
        HStack(spacing: 8) {
            Button {
                if hasDraftChanges {
                    showDiscardConfirm = true
                } else {
                    dismiss()
                }
            } label: {
                Image(systemName: "xmark")
                    .payScopeRoundIcon()
            }
            .accessibilityLabel("Schließen")
            .confirmationDialog(
                "Änderungen verwerfen?",
                isPresented: $showDiscardConfirm,
                titleVisibility: .visible
            ) {
                Button("Änderungen verwerfen", role: .destructive) {
                    dismiss()
                }
                Button("Weiter bearbeiten", role: .cancel) { }
            }

            dateButton(palette: palette)

            if hasExistingEntryForSelectedDate {
                Button {
                    showDeleteConfirm = true
                } label: {
                    Image(systemName: "trash")
                        .payScopeRoundIcon(foreground: .red)
                }
                .accessibilityLabel("Löschen")
            }

            Button {
                save()
            } label: {
                Image(systemName: "checkmark")
                    .payScopeRoundIcon(
                        fill: isSaveValid ? palette.accent.fill : .payScopeField,
                        foreground: isSaveValid ? palette.accent.onFill : .secondary
                    )
            }
            .disabled(!isSaveValid)
            .accessibilityLabel("Speichern")
        }
        .buttonStyle(PayScopePressButtonStyle(pressedScale: 0.95))
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, 18)
        .padding(.top, 24)
        .frame(height: Self.topBarHeight, alignment: .top)
    }

    /// Shows the day between the round buttons; a tap opens the calendar below.
    private func dateButton(palette: CalendarPalette) -> some View {
        Button(action: toggleDateEditor) {
            VStack(spacing: 0) {
                Text(dateCaption)
                    .payScopeText(13, .semibold, relativeTo: .footnote)
                    .foregroundStyle(.secondary)
                HStack(spacing: 5) {
                    Text(dateText)
                        .payScopeText(17, .bold)
                        .foregroundStyle(Color.primary)
                        .payScopeTextTransition(value: dateText)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(palette.accent.text)
                        .rotationEffect(.degrees(isDateEditorVisible ? 180 : 0))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PayScopePressButtonStyle(pressedScale: 1, pressedOpacity: 0.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isDateEditorVisible ? "Kalender schließen" : "Datum ändern")
        .accessibilityValue("\(dateCaption), \(dateText)")
        .accessibilityAddTraits(.isButton)
    }

    private var dateCaption: String {
        let weekday = selectedDate.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "de_DE")))
        // The plus tab opens on today, which may already be taken.
        return previewEntry == nil && hasExistingEntryForSelectedDate ? "\(weekday) · Eintrag vorhanden" : weekday
    }

    private var dateText: String {
        let style = Date.FormatStyle.dateTime.day().month(.wide).locale(Locale(identifier: "de_DE"))
        let isThisYear = Calendar.current.isDate(selectedDate, equalTo: Date(), toGranularity: .year)
        return selectedDate.formatted(isThisYear ? style : style.year())
    }

    private func toggleDateEditor() {
        isDateEditorVisible.toggle()
    }

    private func storedTypes(in month: DateInterval) -> [Date: DayType] {
        let stored = localStore.loadAll(in: month) + allEntriesEffective
        return Dictionary(
            stored.filter(\.isRealTrackedDay).map { ($0.date.startOfDayLocal(), $0.type) },
            uniquingKeysWith: { _, current in current }
        )
    }

    private func handleAppear() {
        selectedDate = date.startOfDayLocal()
        hasUnsavedUserChanges = false
        if usesSeededContext {
            applySeededData()
        } else if previewEntry == nil {
            Task { await load(for: selectedDate) }
        }
        loadedDraft = currentDraft
    }

    private func applySeededData() {
        allEntries = seededEntries
        localEntries = []
        if !seededHolidayDays.isEmpty {
            holidayDays = seededHolidayDays
        }
        mergeLookbackHistoryFromLocalStore(for: selectedDate)
        applyLoadedEntries(allEntriesEffective, for: selectedDate)
    }

    /// Seeded entries only cover the calendar's visible window. A credited
    /// day needs the full 13-week history of its weekday, so merge the
    /// missing reference days from the local store.
    private func mergeLookbackHistoryFromLocalStore(for day: Date) {
        let dayStart = day.startOfDayLocal()
        let interval = DateInterval(
            start: dayStart.addingDays(-CreditedSnapshotRefresher.historyDays(for: settings)),
            end: dayStart.addingDays(1)
        )
        let knownDays = Set((localEntries + allEntries).map { dayKey($0.date) })
        let history = localStore.loadAll(in: interval)
            .filter { $0.isRealTrackedDay && !knownDays.contains(dayKey($0.date)) }
        localEntries.append(contentsOf: history)
        rebuildEntryCaches()
    }

    /// Keeps the current input when it moves to an empty day and asks before an
    /// existing entry would replace it.
    private func requestDateChange(to newValue: Date) {
        let day = newValue.startOfDayLocal()
        guard !day.isSameLocalDay(as: selectedDate) else { return }
        if hasDraftChanges {
            guard !hasStoredEntry(on: day) else {
                conflictingDay = day
                return
            }
            carriedDraftDay = day
        }
        selectedDate = day
    }

    private func hasStoredEntry(on day: Date) -> Bool {
        if allEntriesEffective.contains(where: { $0.date.isSameLocalDay(as: day) }) { return true }
        // Seeded entries only cover the calendar's visible window.
        let interval = DateInterval(start: day, end: day.addingDays(1))
        return localStore.loadAll(in: interval).contains { $0.isRealTrackedDay && $0.date.isSameLocalDay(as: day) }
    }

    private func isCarryingDraft(on day: Date) -> Bool {
        carriedDraftDay?.isSameLocalDay(as: day) == true
    }

    private func handleSelectedDateChange(_ newValue: Date) {
        let carriesDraft = isCarryingDraft(on: newValue)
        if !carriesDraft { carriedDraftDay = nil }
        hasUnsavedUserChanges = carriesDraft
        if usesSeededContext {
            mergeLookbackHistoryFromLocalStore(for: newValue)
        }
        if !carriesDraft {
            applyLoadedEntries(allEntriesEffective, for: newValue)
        }
        if usesSeededContext { return }
        Task { await load(for: newValue) }
    }

    private func handleSelectedTypeChange() {
        if isApplyingLoad { return }
        hasUnsavedUserChanges = true
        if selectedType == .manual {
            manualWorkedSeconds = max(0, manualWorkedSeconds)
            creditedOverrideSeconds = nil
            manualBreakOverrideMinutes = nil
            isBreakEditorVisible = false
        } else if isCreditedType {
            manualWorkedSeconds = 0
            // keep creditedOverrideSeconds unchanged
            manualBreakOverrideMinutes = nil
            isBreakEditorVisible = false
        } else {
            manualWorkedSeconds = 0
            creditedOverrideSeconds = nil
            clampManualBreakOverride()
        }
    }

    private func handleShiftTimeChange() {
        markUnsavedUserChanges()
        clampManualBreakOverride()
    }

    private func markUnsavedUserChanges() {
        if !isApplyingLoad {
            hasUnsavedUserChanges = true
        }
    }

    private func handleEntriesSignatureChange() {
        // Query results can arrive after .onAppear; only auto-reload while no local draft exists.
        if usesSeededContext { return }
        if isLoading || isApplyingLoad || hasLocalDraftData || hasUnsavedUserChanges { return }
        Task { await load(for: selectedDate) }
    }

    // MARK: Times

    @ViewBuilder
    private func timeFields(tone: CalendarPalette.Tone) -> some View {
        if usesManualDurationInput {
            HHMMInputDurationEditor(title: "Stunden", seconds: $manualWorkedSeconds, accent: tone.text)
        } else if isCreditedType {
            HHMMInputDurationEditor(title: "Gutschrift", seconds: creditedSecondsBinding, accent: tone.text)
        } else {
            let error = shiftValidationMessage

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    HHMMMinuteInput(
                        title: "Start",
                        minuteOfDay: $startMinute,
                        hasValue: $hasStartMinute,
                        accent: tone.text,
                        isInvalid: error != nil,
                        onComplete: {
                            // Correcting only the start must not pull focus away.
                            if !hasEndMinute { endTimeFocusRequest += 1 }
                        }
                    )
                    HHMMMinuteInput(
                        title: shiftTimeRange?.crossesMidnight == true ? "Ende am Folgetag" : "Ende",
                        minuteOfDay: $endMinute,
                        hasValue: $hasEndMinute,
                        accent: tone.text,
                        isInvalid: error != nil,
                        alignment: .trailing,
                        focusRequest: endTimeFocusRequest
                    )
                }

                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .payScopeText(15, .semibold, relativeTo: .subheadline)
                        .foregroundStyle(Color.dayEditorError(for: colorScheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Icons only; the colour of the head already says which one is active.
    private func categorySlider(palette: CalendarPalette) -> some View {
        let types = DayType.allCases
        let inset: CGFloat = 4
        let height: CGFloat = 52
        let selectedIndex = types.firstIndex(of: selectedType) ?? 0
        let tone = palette.tone(for: selectedType)

        return GeometryReader { geometry in
            let segmentWidth = max(1, (geometry.size.width - 2 * inset) / CGFloat(types.count))

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(tone.fill)
                    .frame(width: segmentWidth, height: height - 2 * inset)
                    .offset(x: inset + CGFloat(selectedIndex) * segmentWidth)
                    .animation(reduceMotion ? nil : PayScopeMotion.quick, value: selectedType)
                    .allowsHitTesting(false)

                HStack(spacing: 0) {
                    ForEach(types) { type in
                        Button {
                            selectCategory(type)
                        } label: {
                            Image(systemName: type.icon)
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(type == selectedType ? tone.onFill : Color.primary.opacity(0.7))
                                .frame(width: segmentWidth, height: height)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(type.label)
                        .accessibilityAddTraits(type == selectedType ? .isSelected : [])
                    }
                }
                .padding(.horizontal, inset)
            }
            .background(Color.payScopeCard, in: Capsule())
            .contentShape(Capsule())
            .simultaneousGesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { value in
                        guard abs(value.translation.width) > abs(value.translation.height) else { return }
                        let index = min(types.count - 1, max(0, Int(floor((value.location.x - inset) / segmentWidth))))
                        selectCategory(types[index])
                    }
            )
        }
        .frame(height: height)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Kategorie")
    }

    private func selectCategory(_ type: DayType) {
        guard selectedType != type else { return }
        categoryFeedbackTrigger += 1
        selectedType = type
    }

    // MARK: Result

    @ViewBuilder
    private func durationNote(palette: CalendarPalette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(durationNoteText)
                .payScopeText(15, relativeTo: .subheadline)
                .fixedSize(horizontal: false, vertical: true)

            if isCreditedType, creditedOverrideSeconds != nil {
                Button {
                    creditedOverrideSeconds = nil
                } label: {
                    Label("Auf \(CalendarText.hours(creditedBaselineSeconds())) h zurücksetzen", systemImage: "arrow.counterclockwise")
                        .payScopeText(16, .semibold)
                        .foregroundStyle(palette.accent.text)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PayScopePressButtonStyle(pressedScale: 1, pressedOpacity: 0.5))
                .padding(.bottom, -10)
            }
        }
    }

    private var durationNoteText: String {
        if usesManualDurationInput { return "Zählt ohne Start, Ende und Pause." }
        if creditedOverrideSeconds != nil {
            return "Von Hand geändert. Berechnet wären \(CalendarText.hours(creditedBaselineSeconds())) h."
        }
        return creditedComputationDescription
    }

    private func resultRow(tone: CalendarPalette.Tone) -> some View {
        let metrics = currentPreviewMetrics
        let payLabel = payShare < 1 ? "Lohn netto" : "Lohn"
        let pay = isSaveValid
            ? PayScopeFormatters.currencyString(cents: Int((Double(metrics.grossPayCents) * payShare).rounded()))
            : "–"

        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            if selectedType == .work {
                resultValue("Arbeitszeit", isSaveValid ? CalendarText.hours(metrics.netSeconds) + " h" : "–", tone: tone)
                Spacer(minLength: 0)
                resultValue(payLabel, pay, tone: tone, alignment: .trailing)
            } else {
                Text(payLabel)
                    .payScopeText(17, .semibold)
                    .foregroundStyle(tone.text)
                Spacer(minLength: 0)
                Text(pay)
                    .payScopeText(22, .bold, relativeTo: .title2)
                    .monospacedDigit()
            }
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private func resultValue(
        _ title: String,
        _ value: String,
        tone: CalendarPalette.Tone,
        alignment: HorizontalAlignment = .leading
    ) -> some View {
        VStack(alignment: alignment, spacing: 0) {
            Text(title)
                .payScopeText(14, .semibold, relativeTo: .subheadline)
                .foregroundStyle(tone.text)
            Text(value)
                .payScopeText(22, .bold, relativeTo: .title2)
                .monospacedDigit()
                .minimumScaleFactor(0.7)
                .payScopeNumericTransition(value: value)
        }
    }

    // MARK: Templates and break

    private func templateSection(palette: CalendarPalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Vorlage")
                .payScopeText(17, .semibold)
                .accessibilityAddTraits(.isHeader)

            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { index in
                    templateButton(index: index, palette: palette)
                }
            }
        }
    }

    private func templateButton(index: Int, palette: CalendarPalette) -> some View {
        let isSelected = isShortcutActive(at: index)

        return Button {
            onShortcutTap(index: index)
        } label: {
            VStack(spacing: 0) {
                Text(shortcutTitle(for: index))
                    .payScopeText(15, .semibold, relativeTo: .subheadline)
                    .foregroundStyle(isSelected ? palette.accent.text : Color.primary)
                Text(shortcutDetail(for: index))
                    .payScopeText(13, relativeTo: .footnote)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Color.payScopeField, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(palette.accent.fill, lineWidth: 2)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(PayScopePressButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func breakSection(palette: CalendarPalette) -> some View {
        VStack(spacing: 12) {
            Button(action: openBreakEditor) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Pause")
                            .payScopeText(17, .semibold)
                        Text(breakNote)
                            .payScopeText(14, relativeTo: .subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Text(hasValidShiftRange ? "\(breakMinutes) min" : "–")
                        .payScopeText(20, .semibold, relativeTo: .title3)
                        .monospacedDigit()
                        .payScopeNumericTransition(value: breakMinutes)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isBreakEditorVisible ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PayScopePressButtonStyle(pressedScale: 1, pressedOpacity: 0.5))
            .disabled(!hasValidShiftRange)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(isBreakEditorVisible ? "Schließt die Pausenbearbeitung" : "Öffnet die Pausenbearbeitung")

            if isBreakEditorVisible, hasValidShiftRange {
                breakAdjustmentControls(palette: palette)
                    .padding(.horizontal, -4)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(Color.payScopeField, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var breakNote: String {
        guard hasValidShiftRange else { return "wird automatisch berechnet" }
        guard manualBreakOverrideMinutes != nil else { return "automatisch" }
        return "von Hand, automatisch wären \(automaticBreakBaseMinutes(for: totalGrossMinutes)) min"
    }

    private func breakAdjustmentControls(palette: CalendarPalette) -> some View {
        HStack(spacing: 5) {
            ForEach([-10, -5, -1], id: \.self) { breakAdjustmentButton(delta: $0) }
            Button {
                manualBreakOverrideMinutes = nil
            } label: {
                breakChip("Auto", foreground: palette.accent.text)
            }
            .accessibilityLabel("Pause automatisch berechnen")
            ForEach([1, 5, 10], id: \.self) { breakAdjustmentButton(delta: $0) }
        }
        .buttonStyle(PayScopePressButtonStyle())
    }

    private func breakAdjustmentButton(delta: Int) -> some View {
        Button {
            adjustBreak(by: delta)
        } label: {
            breakChip(delta < 0 ? "−\(-delta)" : "+\(delta)", foreground: .primary)
        }
        .accessibilityLabel(delta < 0 ? "\(-delta) Minuten weniger" : "\(delta) Minuten mehr")
    }

    private func breakChip(_ title: String, foreground: Color) -> some View {
        Text(title)
            .payScopeText(15, .semibold, relativeTo: .subheadline)
            .monospacedDigit()
            .foregroundStyle(foreground)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color.payScopeCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
    }

    private var currentPreviewMetrics: DayEditorPreviewMetrics {
        let result = previewComputation
        let netSeconds: Int
        let grossPayCents: Int

        switch result {
        case let .ok(valueSeconds, valueCents), let .warning(valueSeconds, valueCents, _):
            netSeconds = valueSeconds
            grossPayCents = valueCents
        case .error:
            netSeconds = 0
            grossPayCents = 0
        }

        return DayEditorPreviewMetrics(
            netSeconds: netSeconds,
            grossPayCents: grossPayCents,
            pauseSeconds: usesManualDurationInput ? 0 : (selectedType == .work ? breakMinutes * 60 : 0)
        )
    }

    private var totalGrossSeconds: Int {
        totalGrossMinutes * 60
    }

    private var totalGrossMinutes: Int {
        shiftTimeRange?.durationMinutes ?? 0
    }

    private var hasCompleteShiftTime: Bool {
        hasStartMinute && hasEndMinute
    }

    private var hasValidShiftRange: Bool {
        shiftTimeRange != nil
    }

    private var shiftTimeRange: ShiftTimeRange? {
        guard hasCompleteShiftTime else { return nil }
        return ShiftTimeRange(
            startMinute: ShiftTimeRange.normalizedClockMinute(startMinute),
            endClockMinute: endMinute
        )
    }

    private var isCreditedType: Bool {
        selectedType == .vacation || selectedType == .holiday || selectedType == .sick
    }

    private var creditedComputationDescription: String {
        if selectedType == .vacation, settings.effectiveVacationCreditingMode == .fixedValue {
            return "Dieser Urlaubstag nutzt den festen Wert aus den Einstellungen."
        }
        if selectedType == .holiday, settings.effectiveHolidayCreditingMode == .fixedValue {
            return "Dieser Feiertag nutzt den festen Wert aus den Einstellungen."
        }
        return "Dieser Typ wird automatisch mit der \(settings.vacationLookbackCount)-Wochen-Regel berechnet."
    }

    private var usesManualDurationInput: Bool {
        selectedType == .manual
    }

    private var currentDraft: DayEditorDraft {
        DayEditorDraft(
            type: selectedType,
            // Only fields that matter for the type: loading also clears the others.
            startMinute: selectedType == .work && hasStartMinute ? startMinute : nil,
            endMinute: selectedType == .work && hasEndMinute ? endMinute : nil,
            breakOverrideMinutes: selectedType == .work ? manualBreakOverrideMinutes : nil,
            manualWorkedSeconds: usesManualDurationInput ? manualWorkedSeconds : 0,
            creditedOverrideSeconds: isCreditedType ? creditedOverrideSeconds : nil
        )
    }

    private var hasDraftChanges: Bool {
        guard let loadedDraft else { return false }
        return loadedDraft != currentDraft
    }

    private var hasLocalDraftData: Bool {
        if selectedType != .work { return true }
        if usesManualDurationInput {
            return manualWorkedSeconds > 0
        }
        return hasStartMinute || hasEndMinute || breakMinutes > 0
    }

    private var entriesSignature: Int {
        entryCache.signature
    }

    private func rebuildEntryCaches() {
        let merged = Dictionary(
            (localEntries + allEntries).map { (dayKey($0.date), $0) },
            uniquingKeysWith: { existing, candidate in
                preferredEntryForSameDay(existing: existing, candidate: candidate)
            }
        )
        let effectiveEntries = merged.values.filter(\.isRealTrackedDay).sorted { $0.date > $1.date }

        entryCache = DayEditorEntryCache(
            effectiveEntries: effectiveEntries,
            entriesByDate: service.makeEntriesByDateLookup(from: effectiveEntries),
            signature: signature(for: effectiveEntries)
        )
    }

    private func preferredEntryForSameDay(existing: DayEntry, candidate: DayEntry) -> DayEntry {
        if existing.isRealTrackedDay != candidate.isRealTrackedDay {
            return candidate.isRealTrackedDay ? candidate : existing
        }
        return candidate.updatedAt > existing.updatedAt ? candidate : existing
    }

    private func signature(for entries: [DayEntry]) -> Int {
        var hasher = Hasher()
        for day in entries {
            hasher.combine(day.date.timeIntervalSinceReferenceDate)
            hasher.combine(day.type.rawValue)
            hasher.combine(day.manualWorkedSeconds ?? -1)
            hasher.combine(day.creditedOverrideSeconds ?? -1)
            hasher.combine(day.shiftStart?.timeIntervalSinceReferenceDate ?? 0)
            hasher.combine(day.shiftEnd?.timeIntervalSinceReferenceDate ?? 0)
            hasher.combine(day.breakSeconds ?? -1)
        }
        return hasher.finalize()
    }

    private var previewDayEntry: DayEntry {
        let preview = DayEntry(date: selectedDate.localCivilDayAtUTCMidnight(), type: selectedType)
        preview.creditedOverrideSeconds = isCreditedType ? creditedOverrideSeconds.map { max(0, $0) } : nil
        if usesManualDurationInput {
            preview.manualWorkedSeconds = max(0, manualWorkedSeconds)
            return preview
        }
        let clampedBreakSeconds = (selectedType == .work) ? max(0, min(breakMinutes * 60, totalGrossSeconds)) : 0
        if let range = shiftTimeRange,
           let start = range.startDate(on: selectedDate),
           let end = range.endDate(on: selectedDate) {
            preview.shiftStart = start
            preview.shiftEnd = end
            preview.breakSeconds = clampedBreakSeconds
        }
        return preview
    }

    private var previewComputation: ComputationResult {
        // When the editor is opened from the calendar, use the exact result that
        // rendered that calendar cell until the user changes the draft. This
        // prevents separate 13-week snapshots from drifting for credited days.
        if !hasUnsavedUserChanges,
           selectedDate.isSameLocalDay(as: date),
           selectedType == previewEntry?.type,
           isCreditedType,
           let seededComputation {
            return seededComputation
        }

        return service.dayComputation(
            for: previewDayEntry,
            entriesByDate: entryCache.entriesByDate,
            settings: settings
        )
    }

    private var isSaveValid: Bool {
        if isCreditedType { return true }
        if usesManualDurationInput { return manualWorkedSeconds > 0 }
        // Work
        return hasValidShiftRange && breakMinutes * 60 <= totalGrossSeconds
    }

    private var shiftValidationMessage: String? {
        guard selectedType == .work else { return nil }
        guard hasCompleteShiftTime else { return nil }
        guard hasValidShiftRange else { return "Start und Ende dürfen nicht gleich sein." }
        let gross = totalGrossSeconds
        if breakMinutes * 60 > gross { return "Pause ist länger als die gesamte Dauer." }
        return nil
    }

    private func isImportedHoliday(_ date: Date) -> Bool {
        let country = normalizedHolidayCode(settings.holidayCountryCode) ?? "DE"
        let subdivision = normalizedHolidayCode(settings.holidaySubdivisionCode)

        return holidayDays.contains { day in
            normalizedHolidayCode(day.countryCode) == country &&
            normalizedHolidayCode(day.subdivisionCode) == subdivision &&
            day.date.isSameLocalDay(as: date)
        }
    }

    private func normalizedHolidayCode(_ code: String?) -> String? {
        guard let code else { return nil }
        let normalized = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return normalized.isEmpty ? nil : normalized
    }

    private func applyLoadedEntries(_ entries: [DayEntry], for dayDate: Date) {
        isApplyingLoad = true
        defer {
            isApplyingLoad = false
            hasUnsavedUserChanges = false
            loadedDraft = currentDraft
        }

        if let existing = entries.first(where: { $0.date.isSameLocalDay(as: dayDate) }) {
            selectedType = existing.type

            if selectedType == .manual {
                manualWorkedSeconds = max(0, existing.manualWorkedSeconds ?? 0)
                manualBreakOverrideMinutes = nil
                if let s = existing.shiftStart {
                    startMinute = minuteOfDay(from: s)
                    hasStartMinute = true
                } else {
                    hasStartMinute = false
                }
                if let e = existing.shiftEnd {
                    endMinute = minuteOfDay(from: e)
                    hasEndMinute = true
                } else {
                    hasEndMinute = false
                }
            } else if isCreditedType {
                manualWorkedSeconds = 0
                creditedOverrideSeconds = existing.creditedOverrideSeconds.map { max(0, $0) }
                manualBreakOverrideMinutes = nil
                hasStartMinute = false
                hasEndMinute = false
            } else {
                manualWorkedSeconds = 0
                creditedOverrideSeconds = nil
                if let s = existing.shiftStart {
                    startMinute = minuteOfDay(from: s)
                    hasStartMinute = true
                } else {
                    hasStartMinute = false
                }
                if let e = existing.shiftEnd {
                    endMinute = minuteOfDay(from: e)
                    hasEndMinute = true
                } else {
                    hasEndMinute = false
                }
                let storedBreakMinutes = max(0, existing.breakSeconds ?? 0) / 60
                inferManualBreakOverride(fromStoredBreakMinutes: storedBreakMinutes)
            }
        } else {
            selectedType = (isImportedHoliday(dayDate) && settings.isPaidHolidayWeekday(dayDate)) ? .holiday : .work
            manualWorkedSeconds = 0
            creditedOverrideSeconds = nil
            hasStartMinute = false
            hasEndMinute = false
            manualBreakOverrideMinutes = nil
        }
    }

    private func reconcileLocalWithCloud(for day: Date) {
        // Merge cloud into local cache (LWW) without writing to cloud.
        let start = day.addingDays(-365)
        let end = day.addingDays(365)
        let cloudEntriesInRange = allEntries.filter { $0.date >= start && $0.date <= end }
        let localEntriesInRange = localEntries.filter { $0.date >= start && $0.date <= end }

        // Dictionary by day string for easy lookup
        func dayKeyForEntry(_ entry: DayEntry) -> String {
            PayScopeFormatters.day.string(from: entry.date)
        }

        var localDict: [String: DayEntry] = [:]
        for e in localEntriesInRange {
            let key = dayKeyForEntry(e)
            if let existing = localDict[key] {
                localDict[key] = preferredEntryForSameDay(existing: existing, candidate: e)
            } else {
                localDict[key] = e
            }
        }
        var cloudDict: [String: DayEntry] = [:]
        for e in cloudEntriesInRange {
            let key = dayKeyForEntry(e)
            if let existing = cloudDict[key] {
                cloudDict[key] = preferredEntryForSameDay(existing: existing, candidate: e)
            } else {
                cloudDict[key] = e
            }
        }

        let tombstonesByDay = Dictionary(
            localStore.loadDeletionTombstones().map { (dayKey($0.date), $0.lastModified) },
            uniquingKeysWith: { current, incoming in
                incoming > current ? incoming : current
            }
        )

        // Merge entries with latest-change-wins while respecting local delete tombstones.
        for key in Set(localDict.keys).union(cloudDict.keys) {
            let localEntry = localDict[key]
            let cloudEntry = cloudDict[key]

            if let cloudEntry = cloudEntry,
               let deletedAt = tombstonesByDay[key],
               deletedAt >= cloudEntry.updatedAt {
                continue
            }

            if localEntry == nil, let cloudEntry = cloudEntry, cloudEntry.isRealTrackedDay {
                localStore.save(cloudEntry)
            } else if let localEntry = localEntry, let cloudEntry = cloudEntry {
                if cloudEntry.isRealTrackedDay && preferredEntryForSameDay(existing: localEntry, candidate: cloudEntry) === cloudEntry {
                    localStore.save(cloudEntry)
                }
            }
        }

        // Reload local entries after reconcile
        let localInterval = DateInterval(start: start, end: end)
        localEntries = localStore.loadAll(in: localInterval).filter(\.isRealTrackedDay)
        rebuildEntryCaches()
    }

    private func load(for dayDate: Date) async {
        if isLoading {
            pendingLoadAfterCurrentCycle = true
            return
        }
        isLoading = true
        defer {
            isLoading = false
            if pendingLoadAfterCurrentCycle {
                pendingLoadAfterCurrentCycle = false
                Task { await load(for: selectedDate) }
            }
        }

        // Load local entries synchronously first
        let start = dayDate.addingDays(-365)
        let end = dayDate.addingDays(365)
        let localInterval = DateInterval(start: start, end: end)
        localEntries = localStore.loadAll(in: localInterval).filter(\.isRealTrackedDay)
        rebuildEntryCaches()

        // Use local entries to populate UI initially
        if !isCarryingDraft(on: dayDate) {
            applyLoadedEntries(allEntriesEffective, for: dayDate)
        }

        // Then fetch from cloud and reconcile
        do {
            let fetchedEntries = try await cloudKitService.fetchDayEntries(in: localInterval)
            let tombstonesByDay = Dictionary(
                localStore.loadDeletionTombstones().map { (dayKey($0.date), $0.lastModified) },
                uniquingKeysWith: { current, incoming in
                    incoming > current ? incoming : current
                }
            )
            allEntries = fetchedEntries.filter { cloudEntry in
                guard let deletedAt = tombstonesByDay[dayKey(cloudEntry.date)] else { return true }
                return deletedAt < cloudEntry.updatedAt
            }
            .filter(\.isRealTrackedDay)
            let year = Calendar.current.component(.year, from: dayDate)
            holidayDays = (try? await cloudKitService.fetchHolidayDays(
                countryCode: normalizedHolidayCode(settings.holidayCountryCode) ?? "DE",
                subdivisionCode: normalizedHolidayCode(settings.holidaySubdivisionCode),
                year: year
            )) ?? []
            reconcileLocalWithCloud(for: dayDate)
            if selectedDate.isSameLocalDay(as: dayDate), !hasUnsavedUserChanges, !isCarryingDraft(on: dayDate) {
                applyLoadedEntries(allEntriesEffective, for: dayDate)
            }
        } catch {
            #if DEBUG
            print("Failed to load day data: \(error)")
            #endif
        }
    }

    private func save() {
        let dayDate = selectedDate.startOfDayLocal()
        let autoCreditedSnapshotSeconds = isCreditedType && creditedOverrideSeconds == nil
            ? currentPreviewMetrics.netSeconds
            : nil
        let utcDayDate = dayDate.localCivilDayAtUTCMidnight()

        let isTodaySave = dayDate.isSameLocalDay(as: Date().startOfDayLocal())
        let existing = allEntriesEffective.first(where: { $0.date.isSameLocalDay(as: dayDate) })

        // If work but invalid shift, treat as delete.
        if selectedType == .work, !hasValidShiftRange {
            if existing != nil {
                let entriesAfterDelete = allEntriesEffective.filter { !$0.date.isSameLocalDay(as: dayDate) }
                hasUnsavedUserChanges = false
                onDaySaved?(dayDate, nil)
                deleteFeedbackTrigger += 1
                dismiss()

                preserveTipBeforeDeletingShift(on: dayDate)
                localStore.delete(on: dayDate)
                allEntries.removeAll { $0.date.isSameLocalDay(as: dayDate) }
                localEntries.removeAll { $0.date.isSameLocalDay(as: dayDate) }
                rebuildEntryCaches()
                refreshFollowingAutoCreditedEntries(changedFrom: dayDate)

                Task { @MainActor in
                    await syncLockScreenWidgetsAndLiveActivity(
                        entries: entriesAfterDelete,
                        isTodayChange: isTodaySave
                    )
                }

                Task {
                    do {
                        try await cloudKitService.deleteDayEntry(on: dayDate)
                    } catch {
                        #if DEBUG
                        print("CloudKit delete failed, local tombstone kept for retry: \(error)")
                        #endif
                    }
                    await AppleCalendarSyncService.shared.deleteEvent(for: dayDate)
                }
            } else {
                hasUnsavedUserChanges = false
                onDaySaved?(dayDate, nil)
                dismiss()
            }
            return
        }

        let target = existing ?? DayEntry(date: utcDayDate)
        target.date = utcDayDate
        target.updatedAt = Date()
        target.type = selectedType
        target.notes = ""

        // Reset fields
        target.shiftStart = nil
        target.shiftEnd = nil
        target.breakSeconds = 0
        target.manualWorkedSeconds = nil
        target.creditedOverrideSeconds = nil

        if isCreditedType {
            // Credited: persist either the manual override or the automatic
            // 13-week result as the binding payroll snapshot for this day.
            target.creditedOverrideSeconds = creditedOverrideSeconds.map { max(0, $0) }
            target.manualWorkedSeconds = autoCreditedSnapshotSeconds.map { max(0, $0) }
        } else if usesManualDurationInput {
            target.manualWorkedSeconds = max(0, manualWorkedSeconds)
        } else {
            // Work: whole shift
            if let range = shiftTimeRange,
               let start = range.startDate(on: selectedDate),
               let end = range.endDate(on: selectedDate) {
                target.shiftStart = start
                target.shiftEnd = end
                target.breakSeconds = max(0, breakMinutes * 60)
            }
        }

        hasUnsavedUserChanges = false
        onDaySaved?(dayDate, target)
        saveFeedbackTrigger += 1
        dismiss()

        localStore.save(target)
        replaceCachedEntry(target)

        Task {
            do {
                try await cloudKitService.saveDayEntry(target)
                localStore.save(target)
            } catch {
                #if DEBUG
                print("CloudKit save failed, persisted locally as fallback: \(error)")
                #endif
            }
            refreshFollowingAutoCreditedEntries(changedFrom: dayDate)
            let mergedEntriesAfterSave = mergedEntriesReplacingDay(on: dayDate, with: target)
            await syncLockScreenWidgetsAndLiveActivity(
                entries: mergedEntriesAfterSave,
                isTodayChange: isTodaySave
            )
            await AppleCalendarSyncService.shared.sync(
                entry: target,
                allEntries: mergedEntriesAfterSave,
                settings: settings
            )


        }
    }

    private func deleteCurrentDay() {
        let dayDate = selectedDate.startOfDayLocal()
        let entriesAfterDelete = allEntriesEffective.filter { !$0.date.isSameLocalDay(as: dayDate) }
        hasUnsavedUserChanges = false
        onDaySaved?(dayDate, nil)
        deleteFeedbackTrigger += 1

        // Delete from local cache
        preserveTipBeforeDeletingShift(on: dayDate)
        localStore.delete(on: dayDate)
        allEntries.removeAll { $0.date.isSameLocalDay(as: dayDate) }
        localEntries.removeAll { $0.date.isSameLocalDay(as: dayDate) }
        rebuildEntryCaches()
        refreshFollowingAutoCreditedEntries(changedFrom: dayDate)

        Task {
            do {
                try await cloudKitService.deleteDayEntry(on: dayDate)
            } catch {
                #if DEBUG
                print("CloudKit delete failed, local tombstone kept for retry: \(error)")
                #endif
            }
            await AppleCalendarSyncService.shared.deleteEvent(for: dayDate)
        }

        // Keep lock-screen widgets fresh for future changes too.
        Task { @MainActor in
            await syncLockScreenWidgetsAndLiveActivity(
                entries: entriesAfterDelete,
                isTodayChange: dayDate.isSameLocalDay(as: Date().startOfDayLocal())
            )
        }
        dismiss()
    }

    @MainActor
    private func syncLockScreenWidgetsAndLiveActivity(entries: [DayEntry], isTodayChange: Bool) async {
        await PayScopeLiveActivityManager.syncAtAppLaunch(settings: settings, entries: entries)
    }


    private func preserveTipBeforeDeletingShift(on day: Date) {
        guard let tip = LocalTipEntryStore.shared.preserveTipBeforeDeletingShift(
            localStore.load(on: day) ?? allEntriesEffective.first { $0.date.isSameLocalDay(as: day) }
        ) else { return }
        Task {
            do {
                try await cloudKitService.saveTipEntry(tip)
                LocalTipEntryStore.shared.markSynced(tip)
            } catch {
                // The local tip remains pending for the next sync.
            }
        }
    }

    private func refreshFollowingAutoCreditedEntries(changedFrom changedDate: Date) {
        // Recalculate from the full local history, not only the entries this
        // editor was seeded with, so every 13-week reference is available.
        let refreshed = CreditedSnapshotRefresher.refreshFollowingEntries(
            changedFrom: changedDate,
            settings: settings,
            store: localStore,
            cloudKitService: cloudKitService,
            service: service
        )
        for day in refreshed {
            replaceCachedEntry(day)
        }
    }

    private func replaceCachedEntry(_ entry: DayEntry) {
        allEntries.removeAll { $0.date.isSameLocalDay(as: entry.date) }
        localEntries.removeAll { $0.date.isSameLocalDay(as: entry.date) }
        localEntries.append(entry)
        rebuildEntryCaches()
    }

    /// Shows the calculated credit; typing a different one overrides it.
    private var creditedSecondsBinding: Binding<Int> {
        Binding(
            get: { max(0, creditedOverrideSeconds ?? currentPreviewMetrics.netSeconds) },
            set: { newValue in
                // The field only knows whole minutes, the calculation also seconds.
                let shown = creditedOverrideSeconds ?? currentPreviewMetrics.netSeconds
                guard newValue / 60 != shown / 60 else { return }
                creditedOverrideSeconds = newValue / 60 == creditedBaselineSeconds() / 60 ? nil : max(0, newValue)
            }
        )
    }

    private func creditedBaselineSeconds() -> Int {
        let probe = DayEntry(date: selectedDate.localCivilDayAtUTCMidnight(), type: selectedType)
        let result = service.dayComputation(for: probe, entriesByDate: entryCache.entriesByDate, settings: settings)
        switch result {
        case let .ok(valueSeconds, _), let .warning(valueSeconds, _, _):
            return valueSeconds
        case .error:
            return 0
        }
    }

    private func isEquivalentEntry(_ lhs: DayEntry, _ rhs: DayEntry) -> Bool {
        lhs.type == rhs.type &&
        lhs.breakSeconds == rhs.breakSeconds &&
        lhs.manualWorkedSeconds == rhs.manualWorkedSeconds &&
        lhs.creditedOverrideSeconds == rhs.creditedOverrideSeconds &&
        lhs.shiftStart == rhs.shiftStart &&
        lhs.shiftEnd == rhs.shiftEnd
    }

    private func mergedEntriesReplacingDay(on dayDate: Date, with entry: DayEntry) -> [DayEntry] {
        var merged = allEntriesEffective.filter { !$0.date.isSameLocalDay(as: dayDate) }
        merged.append(entry)
        return merged.sorted { $0.date < $1.date }
    }

    private func isCredited(_ type: DayType) -> Bool {
        type == .vacation || type == .holiday || type == .sick
    }

    private func minuteOfDay(from date: Date) -> Int {
        let components = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }

    private var isEditingShortcutBinding: Binding<Bool> {
        Binding(
            get: { editingShortcutIndex != nil },
            set: { isPresented in
                if !isPresented {
                    editingShortcutIndex = nil
                }
            }
        )
    }

    private var shortcutEditorSheet: some View {
        NavigationStack {
            VStack(spacing: 16) {
                HStack(spacing: 10) {
                    HHMMMinuteInput(title: "Start", minuteOfDay: $shortcutDraftStartMinute, accent: settings.themeAccent.color, fill: .payScopeField)
                    HHMMMinuteInput(title: "Ende", minuteOfDay: $shortcutDraftEndMinute, accent: settings.themeAccent.color, fill: .payScopeField, alignment: .trailing)
                }

                Button {
                    saveShortcutDraft()
                } label: {
                    Text("Vorlage speichern")
                        .payScopeText(17, .semibold)
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(settings.themeAccent.color)

                Spacer()
            }
            .padding(16)
            .navigationTitle("Neue Vorlage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Abbrechen") {
                        editingShortcutIndex = nil
                    }
                }
            }
        }
        .presentationDetents([.height(260)])
        .presentationBackground(Color.payScopeCard)
    }

    private func onShortcutTap(index: Int) {
        shortcutFeedbackTrigger += 1
        if let shortcut = shiftShortcut(at: index) {
            applyShortcut(shortcut)
            return
        }
        let fallback = defaultShortcut(for: index)
        shortcutDraftStartMinute = fallback.startMinute
        shortcutDraftEndMinute = fallback.endMinute
        editingShortcutIndex = index
    }

    private func applyShortcut(_ shortcut: ShiftShortcut) {
        let clamped = clampedShortcut(shortcut)
        if clamped.isRichTemplate {
            applyShortcutTemplate(clamped)
            return
        }

        withAnimation(PayScopeMotion.quick(reduceMotion: reduceMotion)) {
            startMinute = clamped.startMinute
            endMinute = clamped.endClockMinute
            hasStartMinute = true
            hasEndMinute = true
            manualBreakOverrideMinutes = nil
        }
    }

    private func saveShortcutDraft() {
        guard let index = editingShortcutIndex else { return }
        let fallbackShortcut = clampedShortcut(
            ShiftShortcut(startMinute: shortcutDraftStartMinute, endMinute: shortcutDraftEndMinute)
        )
        let shortcut = clampedShortcut(shortcutForCurrentDraft(fallback: fallbackShortcut))
        setShortcut(shortcut, at: index)
        applyShortcut(shortcut)
        editingShortcutIndex = nil
    }

    private func shortcutTitle(for index: Int) -> String {
        let customName = shortcutName(for: index).trimmingCharacters(in: .whitespacesAndNewlines)
        return customName.isEmpty ? "Vorlage \(index + 1)" : customName
    }

    private func shortcutDetail(for index: Int) -> String {
        guard let shortcut = shiftShortcut(at: index).map(clampedShortcut) else { return "Festlegen" }
        switch shortcut.dayType ?? .work {
        case .work: return shortcut.displayRange.replacingOccurrences(of: "-", with: "–")
        case .manual: return CalendarText.hours(shortcut.manualWorkedSeconds ?? 0) + " h"
        case let type: return type.label
        }
    }

    private func isShortcutActive(at index: Int) -> Bool {
        guard selectedType == .work, hasCompleteShiftTime,
              let shortcut = shiftShortcut(at: index).map(clampedShortcut),
              (shortcut.dayType ?? .work) == .work,
              shortcut.startMinute == startMinute, shortcut.endClockMinute == endMinute else { return false }
        return shortcut.isRichTemplate ? shortcut.breakMinutes == breakMinutes : manualBreakOverrideMinutes == nil
    }

    private func shortcutName(for index: Int) -> String {
        switch index {
        case 0: return settingsShortcutName1
        case 1: return settingsShortcutName2
        case 2: return settingsShortcutName3
        default: return ""
        }
    }

    private func shiftShortcut(at index: Int) -> ShiftShortcut? {
        let raw: String
        switch index {
        case 0: raw = settingsShortcut1
        case 1: raw = settingsShortcut2
        case 2: raw = settingsShortcut3
        default: return nil
        }
        return ShiftShortcut(rawValue: raw)
    }

    private func setShortcut(_ shortcut: ShiftShortcut, at index: Int) {
        switch index {
        case 0: settings.shiftShortcut1 = shortcut.rawValue
        case 1: settings.shiftShortcut2 = shortcut.rawValue
        case 2: settings.shiftShortcut3 = shortcut.rawValue
        default: return
        }
        Task { try? await cloudKitService.saveSettings(settings) }
    }

    private func shortcutForCurrentDraft(fallback: ShiftShortcut) -> ShiftShortcut {
        let earliestStart = fallback.startMinute
        let latestEnd = fallback.endMinute
        let grossMinutes = fallback.durationMinutes
        let clampedBreakMinutes = selectedType == .work ? max(0, min(breakMinutes, grossMinutes)) : 0

        let shouldStoreRichTemplate = selectedType != .work || clampedBreakMinutes > 0

        guard shouldStoreRichTemplate else {
            return ShiftShortcut(startMinute: earliestStart, endMinute: latestEnd)
        }

        let payload = ShiftShortcutPayload(
            startMinute: earliestStart,
            endMinute: latestEnd,
            dayTypeRaw: selectedType.rawValue,
            segments: [],
            breakMinutes: clampedBreakMinutes,
            manualWorkedSeconds: selectedType == .manual ? max(0, manualWorkedSeconds) : nil,
            creditedOverrideSeconds: isCredited(selectedType) ? creditedOverrideSeconds.map { max(0, $0) } : nil
        )
        return ShiftShortcut(startMinute: earliestStart, endMinute: latestEnd, payload: payload)
    }

    private func applyShortcutTemplate(_ shortcut: ShiftShortcut) {
        let targetType = shortcut.dayType ?? .work

        isApplyingLoad = true
        defer { isApplyingLoad = false }

        selectedType = targetType

        manualWorkedSeconds = 0
        creditedOverrideSeconds = nil

        if targetType == .manual {
            manualWorkedSeconds = max(0, shortcut.manualWorkedSeconds ?? 0)
            manualBreakOverrideMinutes = nil
            hasStartMinute = false
            hasEndMinute = false
            return
        }

        if isCredited(targetType) {
            creditedOverrideSeconds = shortcut.creditedOverrideSeconds.map { max(0, $0) }
            manualBreakOverrideMinutes = nil
            hasStartMinute = false
            hasEndMinute = false
            return
        }

        startMinute = shortcut.startMinute
        endMinute = shortcut.endClockMinute
        hasStartMinute = true
        hasEndMinute = true
        inferManualBreakOverride(fromStoredBreakMinutes: max(0, min(shortcut.breakMinutes, shortcut.durationMinutes)))
    }

    private func clampedShortcut(_ shortcut: ShiftShortcut) -> ShiftShortcut {
        let range = normalizedShortcutRange(start: shortcut.startMinute, end: shortcut.endMinute)
        guard let payload = shortcut.payload else {
            return ShiftShortcut(startMinute: range.startMinute, endMinute: range.endMinuteOffset)
        }

        let earliestStart = range.startMinute
        let latestEnd = range.endMinuteOffset
        let dayType = (payload.dayTypeRaw.flatMap { DayType(rawValue: $0) }) ?? .work
        let grossMinutes = range.durationMinutes

        let normalizedPayload = ShiftShortcutPayload(
            startMinute: earliestStart,
            endMinute: latestEnd,
            dayTypeRaw: dayType.rawValue,
            segments: [],
            breakMinutes: dayType == .work ? max(0, min(payload.breakMinutes, grossMinutes)) : 0,
            manualWorkedSeconds: dayType == .manual ? max(0, payload.manualWorkedSeconds ?? 0) : nil,
            creditedOverrideSeconds: isCredited(dayType) ? payload.creditedOverrideSeconds.map { max(0, $0) } : nil
        )

        return ShiftShortcut(
            startMinute: earliestStart,
            endMinute: latestEnd,
            payload: normalizedPayload
        )
    }

    private func normalizedShortcutRange(start: Int, end: Int) -> ShiftTimeRange {
        let clampedStart = max(0, min(ShiftTimeRange.minutesPerDay - 1, ShiftTimeRange.normalizedClockMinute(start)))

        if end >= ShiftTimeRange.minutesPerDay,
           let range = ShiftTimeRange(
            startMinute: clampedStart,
            endMinuteOffset: min(end, ShiftTimeRange.maxEndMinuteOffset)
           ) {
            return range
        }

        if let range = ShiftTimeRange(startMinute: clampedStart, endClockMinute: end) {
            return range
        }

        let fallbackEnd = min(ShiftTimeRange.maxEndMinuteOffset, clampedStart + 60)
        return ShiftTimeRange(startMinute: clampedStart, endMinuteOffset: fallbackEnd)!
    }

    private func defaultShortcut(for index: Int) -> ShiftShortcut {
        let defaults = [
            ShiftShortcut(startMinute: 6 * 60, endMinute: 14 * 60),
            ShiftShortcut(startMinute: 9 * 60, endMinute: 17 * 60),
            ShiftShortcut(startMinute: 14 * 60, endMinute: 22 * 60)
        ]
        return clampedShortcut(defaults[min(max(index, 0), defaults.count - 1)])
    }

    private func automaticBreakBaseMinutes(for grossMinutes: Int) -> Int {
        let sixHoursWithTolerance = 6 * 60 + 15
        let nineHoursWithTolerance = 9 * 60 + 15

        if grossMinutes <= sixHoursWithTolerance { return 0 }
        if grossMinutes <= nineHoursWithTolerance { return 30 }
        return 45
    }

    private func inferManualBreakOverride(fromStoredBreakMinutes storedBreakMinutes: Int) {
        let grossMinutes = totalGrossMinutes
        let clampedStoredBreak = max(0, min(storedBreakMinutes, grossMinutes))
        let auto = automaticBreakBaseMinutes(for: grossMinutes)
        if clampedStoredBreak == auto {
            manualBreakOverrideMinutes = nil
        } else {
            manualBreakOverrideMinutes = clampedStoredBreak
        }
    }

    private func clampManualBreakOverride() {
        guard let manualBreakOverrideMinutes else { return }
        let grossMinutes = totalGrossMinutes
        self.manualBreakOverrideMinutes = max(0, min(manualBreakOverrideMinutes, grossMinutes))
    }

    private func openBreakEditor() {
        withAnimation(PayScopeMotion.quick(reduceMotion: reduceMotion)) {
            isBreakEditorVisible.toggle()
        }
    }

    private func adjustBreak(by deltaMinutes: Int) {
        let targetValue = breakMinutes + deltaMinutes
        let grossMinutes = totalGrossMinutes
        let clampedValue = max(0, min(targetValue, grossMinutes))
        let autoValue = automaticBreakBaseMinutes(for: grossMinutes)
        manualBreakOverrideMinutes = (clampedValue == autoValue) ? nil : clampedValue
    }

    private var breakMinutes: Int {
        guard selectedType == .work else { return 0 }
        let grossMinutes = totalGrossMinutes
        if let manualBreakOverrideMinutes {
            return max(0, min(manualBreakOverrideMinutes, grossMinutes))
        }
        return min(grossMinutes, automaticBreakBaseMinutes(for: grossMinutes))
    }
}

/// Month to pick the day of the entry from; dots mark days that have one.
private struct DayEditorCalendar: View {
    let selection: Date
    let palette: CalendarPalette
    let storedTypes: (DateInterval) -> [Date: DayType]
    let onPick: (Date) -> Void

    @State private var month: Date
    @State private var types: [Date: DayType] = [:]

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "de_DE")
        calendar.firstWeekday = 2
        return calendar
    }()

    init(
        selection: Date,
        palette: CalendarPalette,
        storedTypes: @escaping (DateInterval) -> [Date: DayType],
        onPick: @escaping (Date) -> Void
    ) {
        self.selection = selection
        self.palette = palette
        self.storedTypes = storedTypes
        self.onPick = onPick
        _month = State(initialValue: selection.startOfMonthLocal())
    }

    private var days: [Date?] {
        let leading = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
        let count = calendar.range(of: .day, in: .month, for: month)?.count ?? 0
        return Array(repeating: nil, count: leading)
            + (0..<count).map { calendar.date(byAdding: .day, value: $0, to: month) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 4) {
                HStack(spacing: 0) {
                    Text(month.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "de_DE"))))
                        .payScopeText(17, .semibold)
                        .padding(.leading, 8)
                    Spacer()
                    monthButton(offset: -1, symbol: "chevron.left", label: "Vorheriger Monat")
                    monthButton(offset: 1, symbol: "chevron.right", label: "Nächster Monat")
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
                    ForEach(["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"], id: \.self) { day in
                        Text(day)
                            .payScopeText(13, .semibold, relativeTo: .footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 24)
                            .accessibilityHidden(true)
                    }
                    ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                        if let day {
                            dayButton(day)
                        } else {
                            Color.clear.accessibilityHidden(true)
                        }
                    }
                }
            }
            .padding(8)
            .background(Color.payScopeCard, in: RoundedRectangle(cornerRadius: 24, style: .continuous))

            Text("Punkte zeigen Tage mit Eintrag. Tippst du einen an, öffnet sich dieser Eintrag.")
                .payScopeText(14, relativeTo: .subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .onChange(of: month, initial: true) { _, month in
            guard let interval = calendar.dateInterval(of: .month, for: month) else { return }
            types = storedTypes(interval)
        }
    }

    private func monthButton(offset: Int, symbol: String, label: String) -> some View {
        Button {
            if let next = calendar.date(byAdding: .month, value: offset, to: month) {
                month = next
            }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(palette.accent.text)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func dayButton(_ date: Date) -> some View {
        let isSelected = calendar.isDate(date, inSameDayAs: selection)
        let isToday = calendar.isDateInToday(date)
        let type = types[date.startOfDayLocal()]

        return Button {
            onPick(date)
        } label: {
            Text("\(calendar.component(.day, from: date))")
                .payScopeText(17, isSelected || isToday ? .bold : .regular)
                .monospacedDigit()
                .foregroundStyle(isSelected ? palette.accent.onFill : isToday ? palette.accent.text : Color.primary)
                .frame(width: 36, height: 36)
                .background(isSelected ? palette.accent.fill : Color.clear, in: Circle())
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .top)
                .overlay(alignment: .bottom) {
                    if let type {
                        Circle()
                            .fill(palette.tone(for: type).fill)
                            .frame(width: 5, height: 5)
                            .padding(.bottom, 2)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(Locale(identifier: "de_DE"))))
        .accessibilityValue([isToday ? "Heute" : nil, type?.label].compactMap(\.self).joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Opaque version of a category tint, so scrolled content never shines through.
private struct DayEditorHeadSurface: View {
    let tint: Color

    var body: some View {
        ZStack {
            Color.payScopeCard
            tint
        }
    }
}

/// White field with its label above the large digits. The whole card is the
/// tap target, not only the digits.
private struct DayEditorFieldCard<Digits: View>: View {
    let title: String
    let accent: Color
    let fill: Color
    let isFocused: Bool
    var alignment: HorizontalAlignment = .leading
    let onTap: () -> Void
    @ViewBuilder let digits: Digits

    var body: some View {
        VStack(alignment: alignment, spacing: 0) {
            Text(title)
                .payScopeText(14, .semibold, relativeTo: .subheadline)
                .minimumScaleFactor(0.8)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            HStack(spacing: 0) { digits }
                // Two fields share the row, so the digits stop growing here.
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .padding(alignment == .trailing ? .trailing : .leading, -2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
        .background(fill, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(accent, lineWidth: 2)
                .opacity(isFocused ? 1 : 0)
        }
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onTapGesture(perform: onTap)
    }
}

private extension Color {
    static func dayEditorError(for colorScheme: ColorScheme) -> Color {
        Color.red.mix(with: colorScheme == .dark ? .white : .black, by: 0.25)
    }
}

private struct DayEditorDigits: View {
    @ScaledMetric(relativeTo: .largeTitle) private var width: CGFloat = 52

    let label: String
    @Binding var text: String
    var color: Color = .primary

    var body: some View {
        TextField(label, text: $text, prompt: Text("--").foregroundStyle(.tertiary))
            .keyboardType(.numberPad)
            .payScopeText(36, .bold, relativeTo: .largeTitle)
            .monospacedDigit()
            .foregroundStyle(color)
            .multilineTextAlignment(.center)
            .frame(width: width)
            .accessibilityLabel(label)
    }
}

private struct DayEditorDigitText: View {
    let text: String
    var color: Color = .primary

    var body: some View {
        Text(text)
            .payScopeText(36, .bold, relativeTo: .largeTitle)
            .foregroundStyle(color)
            .fixedSize()
            .accessibilityHidden(true)
    }
}

private struct DayEditorPreviewMetrics {
    let netSeconds: Int
    let grossPayCents: Int
    let pauseSeconds: Int
}

private struct DayEditorEntryCache {
    var effectiveEntries: [DayEntry] = []
    var entriesByDate: [Date: DayEntry] = [:]
    var signature: Int = 0
}

private struct ShiftShortcut {
    let startMinute: Int
    let endMinute: Int
    let payload: ShiftShortcutPayload?

    init(startMinute: Int, endMinute: Int, payload: ShiftShortcutPayload? = nil) {
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.payload = payload
    }

    init?(rawValue: String) {
        if let data = rawValue.data(using: .utf8),
           let payload = try? JSONDecoder().decode(ShiftShortcutPayload.self, from: data) {
            self.startMinute = payload.startMinute
            self.endMinute = payload.endMinute
            self.payload = payload
            return
        }

        let parts = rawValue.split(separator: "-")
        guard parts.count == 2,
              let start = Int(parts[0]),
              let end = Int(parts[1]) else { return nil }
        self.startMinute = start
        self.endMinute = end
        self.payload = nil
    }

    var rawValue: String {
        guard let payload else { return "\(startMinute)-\(endMinute)" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(payload),
              let string = String(data: data, encoding: .utf8) else {
            return "\(startMinute)-\(endMinute)"
        }
        return string
    }

    var isRichTemplate: Bool {
        payload != nil
    }

    var dayType: DayType? {
        guard let raw = payload?.dayTypeRaw else { return nil }
        return DayType(rawValue: raw)
    }

    var segments: [ShiftShortcutSegment] {
        payload?.segments ?? []
    }

    var breakMinutes: Int {
        max(0, payload?.breakMinutes ?? 0)
    }

    var manualWorkedSeconds: Int? {
        payload?.manualWorkedSeconds
    }

    var creditedOverrideSeconds: Int? {
        payload?.creditedOverrideSeconds
    }

    var range: ShiftTimeRange? {
        if endMinute >= ShiftTimeRange.minutesPerDay {
            return ShiftTimeRange(
                startMinute: startMinute,
                endMinuteOffset: endMinute
            )
        }

        return ShiftTimeRange(
            startMinute: startMinute,
            endClockMinute: endMinute
        )
    }

    var endClockMinute: Int {
        range?.endClockMinute ?? ShiftTimeRange.normalizedClockMinute(endMinute)
    }

    var durationMinutes: Int {
        range?.durationMinutes ?? 0
    }

    var displayRange: String {
        range?.displayRange() ?? "\(ShiftTimeRange.displayMinute(startMinute))-\(ShiftTimeRange.displayMinute(endClockMinute))"
    }
}

private struct ShiftShortcutPayload: Codable, Equatable {
    let startMinute: Int
    let endMinute: Int
    let dayTypeRaw: String?
    let segments: [ShiftShortcutSegment]
    let breakMinutes: Int
    let manualWorkedSeconds: Int?
    let creditedOverrideSeconds: Int?
}

private struct ShiftShortcutSegment: Codable, Equatable {
    let startMinute: Int
    let endMinute: Int
}

private struct HHMMMinuteInput: View {
    let title: String
    @Binding var minuteOfDay: Int
    private var hasValue: Binding<Bool>?
    let accent: Color
    let fill: Color
    let isInvalid: Bool
    /// The end mirrors the start: label and digits sit on the right.
    let alignment: HorizontalAlignment
    /// Increasing this moves the keyboard to the hour field.
    private var focusRequest = 0
    /// Called once the user has typed the last digit.
    private var onComplete: () -> Void = {}

    @Environment(\.colorScheme) private var colorScheme
    @State private var hourText = ""
    @State private var minuteText = ""
    @FocusState private var focusedField: Field?

    private enum Field {
        case hour
        case minute
    }

    init(
        title: String,
        minuteOfDay: Binding<Int>,
        hasValue: Binding<Bool>? = nil,
        accent: Color,
        fill: Color = .payScopeCard,
        isInvalid: Bool = false,
        alignment: HorizontalAlignment = .leading,
        focusRequest: Int = 0,
        onComplete: @escaping () -> Void = {}
    ) {
        self.title = title
        self._minuteOfDay = minuteOfDay
        self.hasValue = hasValue
        self.accent = accent
        self.fill = fill
        self.isInvalid = isInvalid
        self.alignment = alignment
        self.focusRequest = focusRequest
        self.onComplete = onComplete
    }

    var body: some View {
        let color = isInvalid ? Color.dayEditorError(for: colorScheme) : Color.primary

        DayEditorFieldCard(
            title: title,
            accent: accent,
            fill: fill,
            isFocused: focusedField != nil,
            alignment: alignment,
            onTap: { focusedField = .hour }
        ) {
            DayEditorDigits(label: "\(title), Stunde", text: $hourText, color: color)
                .focused($focusedField, equals: .hour)
                .onChange(of: hourText) { oldValue, newValue in
                    handleTextChange(from: oldValue, to: newValue, field: .hour)
                }
            DayEditorDigitText(text: ":", color: color)
            DayEditorDigits(label: "\(title), Minute", text: $minuteText, color: color)
                .focused($focusedField, equals: .minute)
                .onChange(of: minuteText) { oldValue, newValue in
                    handleTextChange(from: oldValue, to: newValue, field: .minute)
                }
        }
        .onAppear { split() }
        .onChange(of: focusRequest) { _, _ in
            focusedField = .hour
        }
        .onChange(of: minuteOfDay) { _, _ in
            guard focusedField == nil else { return }
            split()
        }
        .onChange(of: hasValue?.wrappedValue) { _, _ in
            guard focusedField == nil else { return }
            split()
        }
        .onChange(of: focusedField) { oldValue, newValue in
            if oldValue != nil {
                commitValue(force: true)
            }
            if newValue == nil {
                split()
            }
        }
    }

    private func handleTextChange(from oldValue: String, to newValue: String, field: Field) {
        // Only typing is interpreted; values set from outside stay untouched.
        guard focusedField == field else {
            commitValueIfReady(changedField: field)
            return
        }

        let entry = TimeDigitEntry.resolve(old: oldValue, new: newValue, unit: field == .hour ? .hour : .minute)
        if entry.text != newValue {
            switch field {
            case .hour:
                hourText = entry.text
            case .minute:
                minuteText = entry.text
            }
        }
        // Reads the text just set, so the value is saved before focus moves on.
        commitValueIfReady(changedField: field)
        guard entry.isComplete else { return }
        switch field {
        case .hour:
            focusedField = .minute
        case .minute:
            onComplete()
        }
    }

    private func setHasValueIfNeeded(_ value: Bool) {
        guard let hasValue, hasValue.wrappedValue != value else { return }
        hasValue.wrappedValue = value
    }

    private func commitValueIfReady(changedField: Field) {
        if hourText.isEmpty && minuteText.isEmpty {
            commitValue(force: true)
            return
        }
        switch changedField {
        case .hour where hourText.count >= 2:
            commitValue(force: false)
        case .minute where minuteText.count >= 2:
            commitValue(force: false)
        default:
            break
        }
    }

    private func commitValue(force: Bool) {
        let hasTextValue = !(hourText.isEmpty && minuteText.isEmpty)
        guard force || hasTextValue else { return }

        let rawHours = Int(hourText) ?? 0
        var hours = min(23, rawHours)
        var minutes = min(59, Int(minuteText) ?? 0)
        if rawHours >= 24 {
            hours = 0
            minutes = 0
        }
        if minutes < 0 {
            minutes = 0
        }
        if hours < 0 {
            hours = 0
        }
        let nextMinute = ShiftTimeRange.normalizedClockMinute((hours * 60) + minutes)

        var transaction = Transaction()
        transaction.animation = nil
        withTransaction(transaction) {
            setHasValueIfNeeded(hasTextValue)
            if hasTextValue, minuteOfDay != nextMinute {
                minuteOfDay = nextMinute
            }
        }
    }

    private func split() {
        if let hasValue, !hasValue.wrappedValue {
            if !hourText.isEmpty { hourText = "" }
            if !minuteText.isEmpty { minuteText = "" }
            return
        }
        let clamped = max(0, min(ShiftTimeRange.minutesPerDay - 1, minuteOfDay))
        let hours = clamped / 60
        let minutes = min(59, clamped % 60)
        let nextHourText = String(format: "%02d", hours)
        let nextMinuteText = String(format: "%02d", minutes)
        if hourText != nextHourText { hourText = nextHourText }
        if minuteText != nextMinuteText { minuteText = nextMinuteText }
    }
}

private struct HHMMInputDurationEditor: View {
    let title: String
    @Binding var seconds: Int
    let accent: Color

    @State private var hourText = ""
    @State private var minuteText = ""
    @FocusState private var focusedField: Field?

    private enum Field {
        case hour
        case minute
    }

    var body: some View {
        DayEditorFieldCard(
            title: title,
            accent: accent,
            fill: .payScopeCard,
            isFocused: focusedField != nil,
            onTap: { focusedField = .hour }
        ) {
            DayEditorDigits(label: "\(title), Stunden", text: $hourText)
                .focused($focusedField, equals: .hour)
                .onChange(of: hourText) { oldValue, newValue in
                    handleTextChange(from: oldValue, to: newValue, field: .hour)
                }
            DayEditorDigitText(text: ":")
            DayEditorDigits(label: "\(title), Minuten", text: $minuteText)
                .focused($focusedField, equals: .minute)
                .onChange(of: minuteText) { oldValue, newValue in
                    handleTextChange(from: oldValue, to: newValue, field: .minute)
                }
            DayEditorDigitText(text: " h")
        }
        .onAppear { split() }
        .onChange(of: seconds) { _, _ in
            guard focusedField == nil else { return }
            split()
        }
        .onChange(of: focusedField) { oldValue, newValue in
            if oldValue != nil {
                commitValue(force: true)
            }
            if newValue == nil {
                split()
            }
        }
    }

    private func handleTextChange(from oldValue: String, to newValue: String, field: Field) {
        // Only typing is interpreted; values set from outside stay untouched.
        guard focusedField == field else { return }

        let entry = TimeDigitEntry.resolve(old: oldValue, new: newValue, unit: field == .hour ? .hour : .minute)
        if entry.text != newValue {
            switch field {
            case .hour:
                hourText = entry.text
            case .minute:
                minuteText = entry.text
            }
        }
        // Reads the text just set, so the value is saved before focus moves on.
        commitValueIfReady(changedField: field)
        guard entry.isComplete else { return }
        if field == .hour { focusedField = .minute }
    }

    private func commitValueIfReady(changedField: Field) {
        if hourText.isEmpty && minuteText.isEmpty {
            commitValue(force: true)
            return
        }
        switch changedField {
        case .hour where hourText.count >= 2:
            commitValue(force: false)
        case .minute where minuteText.count >= 2:
            commitValue(force: false)
        default:
            break
        }
    }

    private func commitValue(force: Bool) {
        guard force || !hourText.isEmpty || !minuteText.isEmpty else { return }
        let hours = min(24, Int(hourText) ?? 0)
        let minutes = min(59, Int(minuteText) ?? 0)
        let nextSeconds = max(0, (hours * 3600) + (minutes * 60))

        if seconds != nextSeconds {
            var transaction = Transaction()
            transaction.animation = nil
            withTransaction(transaction) {
                seconds = nextSeconds
            }
        }
    }

    private func split() {
        let clamped = max(0, seconds)
        let hours = min(24, clamped / 3600)
        let minutes = min(59, (clamped % 3600) / 60)
        let nextHourText = String(format: "%02d", hours)
        let nextMinuteText = String(format: "%02d", minutes)
        if hourText != nextHourText { hourText = nextHourText }
        if minuteText != nextMinuteText { minuteText = nextMinuteText }
    }
}

#Preview("Day Editor") {
    // Preview using minimal static data (SwiftData previews removed)
    let today = Date().startOfDayLocal()
    let settings = Settings()
    return DayEditorView(date: today, settings: settings, onDaySaved: nil)
}

private struct DayEditorDraft: Equatable {
    let type: DayType
    let startMinute: Int?
    let endMinute: Int?
    let breakOverrideMinutes: Int?
    let manualWorkedSeconds: Int
    let creditedOverrideSeconds: Int?
}

/// Protects unsaved edits from an accidental swipe. iOS 27 asks right on the
/// swipe; earlier versions keep the sheet open and ask via the close button.
private struct DiscardDraftGuard: ViewModifier {
    let hasChanges: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 27.0, *) {
            content.dismissalConfirmationDialog("Änderungen verwerfen?", shouldPresent: hasChanges) {
                Button("Änderungen verwerfen", role: .destructive) { }
                Button("Weiter bearbeiten", role: .cancel) { }
            }
        } else {
            content.interactiveDismissDisabled(hasChanges)
        }
    }
}
