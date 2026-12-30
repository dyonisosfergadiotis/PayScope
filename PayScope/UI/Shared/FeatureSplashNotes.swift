import SwiftUI

struct FeatureSplashItem: Identifiable {
    let symbol: String
    let title: String
    let text: String

    var id: String { title }
}

/// The most visible changes of a version, shown once after the update. The
/// complete list lives in the release notes. Use a new key for new notes.
enum FeatureSplashNotes {
    static let storageKey = "payscope.featureSplash.v2.0.seen"

    static let items: [FeatureSplashItem] = [
        FeatureSplashItem(
            symbol: "calendar",
            title: "Neue Monatsübersicht",
            text: "Der ganze Monat auf einen Blick. Der gewählte Tag steht mit Zeiten und Verdienst direkt darunter."
        ),
        FeatureSplashItem(
            symbol: "chart.bar.fill",
            title: "Monate vergleichen",
            text: "Die Statistik zeigt dir, wie du im Vergleich zum Vormonat stehst."
        ),
        FeatureSplashItem(
            symbol: "square.and.pencil",
            title: "Schichten schneller eintragen",
            text: "Arbeitszeit und Lohn siehst du schon beim Tippen, der Kalender bleibt dahinter sichtbar."
        ),
        FeatureSplashItem(
            symbol: "hand.tap.fill",
            title: "Alles zu einem Tag",
            text: "Die Tageskarte zeigt Zeiten, Pause und Lohn und zählt bis zum Ende oder zur nächsten Schicht. Tippen öffnet den Editor."
        ),
        FeatureSplashItem(
            symbol: "gearshape.fill",
            title: "Aufgeräumte Einstellungen",
            text: "Schlichter, neu sortiert und mit deinen aktuellen Werten auf der ersten Seite."
        )
    ]
}

struct FeatureSplashSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    let items: [FeatureSplashItem]
    let settings: Settings
    let onDone: () -> Void

    var body: some View {
        let accent = CalendarPalette(settings: settings, colorScheme: colorScheme, contrast: contrast).accent

        ScrollView {
            VStack(spacing: 40) {
                Text("Neu in PayScope")
                    .payScopeText(34, .bold, relativeTo: .largeTitle)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)

                VStack(alignment: .leading, spacing: 26) {
                    ForEach(items) { item in
                        row(item, tint: accent.text)
                    }
                }
            }
            .frame(maxWidth: 480)
            .padding(.horizontal, 32)
            .padding(.top, 64)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button {
                onDone()
                dismiss()
            } label: {
                Text("Fortfahren")
                    .payScopeText(17, .semibold)
                    .foregroundStyle(accent.onFill)
                    .frame(maxWidth: 420, minHeight: 52)
                    .background(accent.fill, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(PayScopePressButtonStyle(pressedScale: 0.97))
            .padding(.horizontal, 28)
            .padding(.top, 12)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity)
            .background(Color.payScopeCard)
        }
        .presentationBackground(Color.payScopeCard)
        .presentationDetents([.large])
    }

    private func row(_ item: FeatureSplashItem, tint: Color) -> some View {
        HStack(spacing: 18) {
            Image(systemName: item.symbol)
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(tint)
                .frame(width: 44)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .payScopeText(16, .semibold)
                Text(item.text)
                    .payScopeText(16)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}
