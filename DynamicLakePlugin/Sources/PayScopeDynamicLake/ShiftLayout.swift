import AppKit
import ShiftCore

/// Native lake components; compact slots do not support vertical stacks.
struct ShiftLayout {
    let view: Presentation
    let now: Date

    private func date(_ value: Date, _ format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.timeZone = .current
        formatter.dateFormat = format
        return formatter.string(from: value)
    }

    var dayLabel: String {
        guard let selected = view.selection else { return "" }
        return date(selected.shift.start, "dd.MM")
    }

    var preview: String {
        guard let selected = view.selection else { return view.detail }
        return "\(date(selected.shift.start, "HH:mm")) → \(date(selected.shift.end, "HH:mm"))"
    }

    func compact(supportsNumericText: Bool) -> [String: Any] {
        guard let selected = view.selection else { return [:] }
        if selected.active { return ["leftSlot": icon, "rightSlot": timer] }
        let label: [String: Any] = supportsNumericText
            ? ["type": "text", "text": dayLabel, "style": "numeric"] : dateBadge
        return ["leftSlot": icon, "rightSlot": label]
    }

    var icon: [String: Any] {
        ["type": "image", "source": "sfSymbol",
         "systemImage": view.stale ? "exclamationmark.triangle.fill" : "briefcase.fill"]
    }

    var timer: [String: Any] {
        guard let selected = view.selection else { return [:] }
        let iso = ISO8601DateFormatter()
        return ["type": "timer", "startDate": iso.string(from: selected.active ? selected.shift.start : now),
                "endDate": iso.string(from: selected.active ? selected.shift.end : selected.shift.start)]
    }

    private var dateBadge: [String: Any] {
        // Square fallback avoids the host cropping a wide image to its icon slot.
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 128, pixelsHigh: 128,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                      isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.size = NSSize(width: 64, height: 64)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        (dayLabel as NSString).draw(in: NSRect(x: 0, y: 22, width: 64, height: 20), withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 17, weight: .semibold),
            .foregroundColor: NSColor.white, .paragraphStyle: paragraph])
        NSGraphicsContext.restoreGraphicsState()
        return ["type": "image", "source": "inlineData", "mimeType": "image/png",
                "base64Data": bitmap.representation(using: .png, properties: [:])!.base64EncodedString()]
    }

    func lake(supportsLayout: Bool) -> [String: Any] {
        guard let selected = view.selection, supportsLayout else {
            return ["title": ["type": "text", "text": "PayScope"],
                    "subtitle": ["type": "text", "text": view.detail]]
        }
        func text(_ value: String) -> [String: Any] {
            ["type": "text", "text": value, "style": "compact", "tint": "gray"]
        }
        let iso = ISO8601DateFormatter()
        let endFormat = Calendar.current.isDate(selected.shift.start, inSameDayAs: selected.shift.end)
            ? "HH:mm" : "dd.MM HH:mm"
        var content: [[String: Any]] = [
            ["type": "hstack", "spacing": 8, "children": [icon,
                ["type": "text", "text": date(selected.shift.start, "EE, dd.MM"), "weight": "semibold"],
                ["type": "spacer"], timer]],
            ["type": "progress", "startDate": iso.string(from: selected.shift.start),
             "endDate": iso.string(from: selected.shift.end), "leftText": "", "rightText": ""],
            ["type": "hstack", "children": [text(date(selected.shift.start, "HH:mm")),
                ["type": "spacer"], text(date(selected.shift.end, endFormat))]]
        ]
        if view.stale { content.append(text("Gespeicherter Plan")) }
        return ["hideHeader": true, "content": content]
    }
}
