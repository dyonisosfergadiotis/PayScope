import Foundation

public struct Shift: Codable, Equatable {
    public let id: String
    public let start: Date
    public let end: Date
    public let updatedAt: Date?
    public init(id: String, start: Date, end: Date, updatedAt: Date? = nil) {
        self.id = id; self.start = start; self.end = end; self.updatedAt = updatedAt
    }
}

public struct Export: Codable {
    public let schemaVersion: Int
    public let generation: String
    public let generatedAt: Date
    public let lastSuccessfulSyncAt: Date?
    public let syncState: String
    public let coverageStart: Date
    public let coverageEnd: Date
    public let shifts: [Shift]

    public static func decode(_ data: Data) throws -> Export {
        guard data.count <= 4 * 1024 * 1024 else { throw ExportError.invalid }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let value = try decoder.decode(Export.self, from: data)
        guard value.schemaVersion == 1, value.coverageEnd > value.coverageStart,
              ["ready", "offline", "signedOut", "disabled", "error"].contains(value.syncState)
        else { throw ExportError.invalid }
        return value
    }
}
public enum ExportError: Error { case invalid }

public struct Selection {
    public let shift: Shift
    public let active: Bool
    public let overlapping: Bool
    public let next: Shift?
}

public enum ShiftSelector {
    public static func select(_ shifts: [Shift], now: Date) -> Selection? {
        let valid = shifts.filter { $0.end > $0.start }
        let future = valid.filter { $0.start > now }.sorted {
            if $0.start != $1.start { return $0.start < $1.start }
            return precedes($0, $1)
        }
        let active = valid.filter { $0.start <= now && now < $0.end }.sorted(by: precedes)
        if let current = active.first {
            return Selection(shift: current, active: true, overlapping: active.count > 1, next: future.first)
        }
        guard let next = future.first else { return nil }
        return Selection(shift: next, active: false, overlapping: false, next: future.dropFirst().first)
    }
    private static func precedes(_ lhs: Shift, _ rhs: Shift) -> Bool {
        if lhs.start != rhs.start { return lhs.start > rhs.start }
        if lhs.updatedAt != rhs.updatedAt { return (lhs.updatedAt ?? .distantPast) > (rhs.updatedAt ?? .distantPast) }
        return lhs.id < rhs.id
    }
}

public struct Presentation {
    public let selection: Selection?
    public let stale: Bool
    public let detail: String
    public init(export: Export?, now: Date) {
        guard let export else {
            selection = nil; stale = true
            detail = "PayScope öffnen und DynamicLake-Freigabe aktivieren."
            return
        }
        guard !["signedOut", "disabled"].contains(export.syncState) else {
            selection = nil; stale = true
            detail = export.syncState == "disabled" ? "DynamicLake-Freigabe ist deaktiviert." : "PayScope mit iCloud verbinden."
            return
        }
        guard export.lastSuccessfulSyncAt != nil else {
            selection = nil; stale = true
            detail = "Noch kein erfolgreicher iCloud-Abgleich. PayScope öffnen und Synchronisation prüfen."
            return
        }
        stale = export.syncState != "ready" || export.lastSuccessfulSyncAt.map {
            now.timeIntervalSince($0) > 300 || $0.timeIntervalSince(now) > 60
        } ?? true
        selection = ShiftSelector.select(export.shifts, now: now)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "dd.MM.yyyy HH:mm"
        let stand = export.lastSuccessfulSyncAt.map { formatter.string(from: $0) } ?? "unbekannt"
        if let selected = selection {
            let label = selected.active ? "Aktuelle Schicht" : "Nächste Schicht"
            var text = "\(label) · \(formatter.string(from: selected.shift.start)) – \(formatter.string(from: selected.shift.end))"
            if selected.overlapping { text += " · Überschneidung im Plan" }
            if stale { text += " · Gespeicherter Plan, Stand \(stand)" }
            detail = text
        } else {
            detail = "Keine Schicht im geladenen Zeitraum bis \(formatter.string(from: export.coverageEnd))."
                + (stale ? " Gespeicherter Plan, Stand \(stand)." : "")
        }
    }
}

/// Host framing is independent of recv boundaries. Reject oversized input before allocation.
public struct FrameDecoder {
    private var buffer = Data()
    public init() {}
    public mutating func append(_ bytes: Data) throws -> [Data] {
        buffer.append(bytes)
        var frames: [Data] = []
        while buffer.count >= 4 {
            let size = buffer.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
            guard size > 0 && size <= 256 * 1024 else { throw ExportError.invalid }
            guard buffer.count >= size + 4 else { break }
            frames.append(Data(buffer.dropFirst(4).prefix(size)))
            buffer = Data(buffer.dropFirst(size + 4))
        }
        return frames
    }
}
