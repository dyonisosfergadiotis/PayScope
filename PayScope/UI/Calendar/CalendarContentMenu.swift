import SwiftUI

/// What the day cells show, as one flat list.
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
            Image(systemName: "eye")
                .payScopeRoundIcon()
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
