import Foundation
import Darwin
import ShiftCore

func log(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }
let environment = ProcessInfo.processInfo.environment
// Resolve the login home independently of the host's sandbox/HOME environment.
let userHome = getpwuid(getuid()).map { URL(fileURLWithPath: String(cString: $0.pointee.pw_dir)) }
    ?? FileManager.default.homeDirectoryForCurrentUser
let defaultDataURL = userHome.appendingPathComponent(
    "Library/Containers/DyonisosFergadiotis.PayScope/Data/Library/Application Support/PayScope/DynamicLake/shifts-v1.json")
// Explicit override for isolated fixture tests; the installed manifest sets no arguments.
let arguments = CommandLine.arguments
let dataURL: URL
if let index = arguments.firstIndex(of: "--export-path"), arguments.indices.contains(index + 1) {
    dataURL = URL(fileURLWithPath: arguments[index + 1])
} else { dataURL = defaultDataURL }


func readExport() -> Export? {
    guard let attributes = try? FileManager.default.attributesOfItem(atPath: dataURL.path),
          let size = attributes[.size] as? NSNumber, size.intValue <= 4 * 1024 * 1024,
          let data = try? Data(contentsOf: dataURL) else { return nil }
    guard let value = try? Export.decode(data) else { return nil }
    // A crashed/closed app must not leave a previous account's plan visible forever.
    guard Date().timeIntervalSince(value.generatedAt) < 180 else { return nil }
    return value
}

// Read-only diagnostic: no socket, no test-data writes and no account identifiers.
if CommandLine.arguments.contains("--diagnose") {
    let value = readExport()
    print("Export: \(dataURL.path)")
    print("Lesbar und gültig: \(value != nil ? "ja" : "nein")")
    print(Presentation(export: value, now: Date()).detail)
    exit(value == nil ? 1 : 0)
}
guard let socketPath = environment["DYNAMICLAKE_JSON_SOCKET"] else {
    log("Bitte über DynamicLake starten. Für Dateidiagnose: --diagnose")
    exit(1)
}
let features = Set((environment["DYNAMICLAKE_PLUGIN_FEATURES"] ?? "").split(separator: ",").map(String.init))
let iso = ISO8601DateFormatter()

final class Connection {
    let fd: Int32
    var decoder = FrameDecoder()
    init(path: String) throws {
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ExportError.invalid }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
            close(fd); throw ExportError.invalid
        }
        withUnsafeMutableBytes(of: &address.sun_path) { target in
            for (index, byte) in bytes.enumerated() { target[index] = UInt8(bitPattern: byte) }
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else { close(fd); throw ExportError.invalid }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout.size(ofValue: yes)))
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout)))
    }
    deinit { close(fd) }
    func send(_ object: [String: Any]) throws {
        let payload = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        guard payload.count <= 64 * 1024 else { throw ExportError.invalid }
        var size = UInt32(payload.count).bigEndian
        var frame = Data(bytes: &size, count: 4)
        frame.append(payload)
        try frame.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.send(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset, 0)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw ExportError.invalid }
                offset += count
            }
        }
    }
    func receive() throws {
        var item = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let result = poll(&item, 1, 1000)
        if result < 0 && errno == EINTR { return }
        guard result >= 0, item.revents & Int16(POLLERR | POLLHUP | POLLNVAL) == 0 else { throw ExportError.invalid }
        guard result > 0 else { return }
        var bytes = [UInt8](repeating: 0, count: 8192)
        let count = recv(fd, &bytes, bytes.count, 0)
        guard count > 0 else { throw ExportError.invalid }
        for frame in try decoder.append(Data(bytes.prefix(count))) {
            if let reply = try JSONSerialization.jsonObject(with: frame) as? [String: Any],
               reply["type"] as? String == "error" || reply["ok"] as? Bool == false {
                log("DynamicLake hat eine Nachricht abgelehnt: \(reply["error"] ?? "unbekannt")")
            }
        }
    }
}

var retry: UInt32 = 1
while true {
    do {
        let connection = try Connection(path: socketPath)
        var activityVisible = false
        var lastKey = ""
        var lastLake = ""
        var lastGeneration: String?
        var connectedAt = Date()
        while true {
            let now = Date()
            let export = readExport()
            let view = Presentation(export: export, now: now)
            let layout = ShiftLayout(view: view, now: now)
            // Each Mac reload exports a new generation, even for unchanged shifts.
            // Re-create because our local flag cannot prove the host still shows it.
            let reloaded = export?.generation != lastGeneration
            if features.contains("lake"), reloaded || view.detail + layout.dayLabel != lastLake {
                try connection.send(["schemaVersion": 1, "type": "lake", "lake": layout.lake(supportsLayout: features.contains("lakeLayout"))])
                lastLake = view.detail + layout.dayLabel
            }
            // „Nächste Schicht“-Activity vorerst deaktiviert; nur laufende Schichten anzeigen.
            // if let selected = view.selection {
            if let selected = view.selection, selected.active {
                // Dates are included so editing an existing shift updates the host timer.
                let key = "\(selected.shift.id)|\(selected.shift.start)|\(selected.shift.end)|\(view.detail)|\(layout.dayLabel)"
                if reloaded || key != lastKey {
                    try connection.send(["schemaVersion": 1, "type": activityVisible && !reloaded ? "update" : "create",
                        // The native HH:mm:ss timer needs the wide compact slot beside the notch.
                        "activityID": "shift", "title": "PayScope", "priority": selected.active ? "normal" : "low", "size": selected.active ? "large" : "small",
                        "surfaces": [
                            "extraLiveActivity": ["leftSlot": layout.icon],
                            "compactLiveActivity": layout.compact(supportsNumericText: features.contains("numericText")),
                            "sneakPeek": ["leftSlot": layout.icon,
                                          "center": ["type": "text", "text": layout.preview, "style": "compact"]]]])
                    lastKey = key
                    activityVisible = true
                }
            } else if activityVisible || reloaded {
                try connection.send(["schemaVersion": 1, "type": "dismiss", "activityID": "shift"])
                activityVisible = false; lastKey = ""
            }
            lastGeneration = export?.generation
            try connection.receive()
            if now.timeIntervalSince(connectedAt) > 30 { retry = 1; connectedAt = now }
        }
    } catch {
        log("DynamicLake-Verbindung unterbrochen; erneuter Versuch in \(retry) s.")
        sleep(retry)
        retry = min(retry * 2, 30)
    }
}
