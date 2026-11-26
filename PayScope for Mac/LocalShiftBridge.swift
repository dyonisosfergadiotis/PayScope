import Foundation
import Security
import CryptoKit
import Darwin

// Same-team keychain entitlement is mandatory. Never fall back to unauthenticated IPC.
nonisolated enum LocalShiftBridge {
    static let group = "8W4U9DBYVS.DyonisosFergadiotis.PayScope"
    static let limit = 4 * 1024 * 1024
    static var ports: [UInt16] { (0..<16).map { UInt16(30000 + (Int(getuid()) % 1500) * 16 + $0) } }
    static func key(create: Bool) -> Data? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "PayScope.DynamicLake.Bridge.v1",
            kSecAttrAccount as String: "local-user", kSecUseDataProtectionKeychain as String: true, kSecAttrAccessGroup as String: group]
        var read = query
        read[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(read as CFDictionary, &result)
        if status == errSecSuccess { return result as? Data }
        guard create, status == errSecItemNotFound else { return nil }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return nil }
        let value = Data(bytes)
        var add = query
        add[kSecValueData as String] = value
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { return key(create: false) }
        return value
    }
    static func mac(_ data: Data, key: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key)))
    }
    static func valid(_ signature: Data, data: Data, key: Data) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(signature, authenticating: data, using: SymmetricKey(data: key))
    }
    static func socketFD() -> Int32 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var timeout = timeval(tv_sec: 1, tv_usec: 0)
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout)))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout)))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4)
        return fd
    }
    static func address(_ port: UInt16) -> sockaddr_in {
        var a = sockaddr_in()
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = port.bigEndian
        a.sin_addr.s_addr = inet_addr("127.0.0.1")
        return a
    }
    static func read(_ fd: Int32, count: Int) -> Data? {
        guard count >= 0, count <= limit else { return nil }
        var bytes = [UInt8](repeating: 0, count: count)
        var offset = 0
        while offset < count {
            let n = bytes.withUnsafeMutableBytes { recv(fd, $0.baseAddress!.advanced(by: offset), count-offset, 0) }
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { return nil }; offset += n
        }
        return Data(bytes)
    }
    static func write(_ fd: Int32, data: Data) -> Bool {
        data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let n = send(fd, buffer.baseAddress!.advanced(by: offset), buffer.count-offset, 0)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { return false }; offset += n
            }
            return true
        }
    }
    static func fetch() -> Data? {
        guard let key = key(create: false) else { return nil }
        for port in ports {
            let fd = socketFD(); defer { close(fd) }
            var a = address(port)
            let connected = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
            guard connected == 0 else { continue }
            guard let nonce = read(fd, count: 36) else { continue }
            let request = Data("request-v1".utf8) + nonce
            guard write(fd, data: mac(request, key: key)),
                  let header = read(fd, count: 4) else { continue }
            let size = header.reduce(0) { ($0 << 8) | Int($1) }
            guard let payload = read(fd, count: size), let signature = read(fd, count: 32),
                  valid(signature, data: Data("response-v1".utf8) + nonce + payload, key: key) else { continue }
            return payload
        }
        return nil
    }
}

nonisolated final class LocalShiftServer: @unchecked Sendable {
    static let shared = LocalShiftServer()
    private let lock = NSLock()
    private var payload = Data()
    private var started = false
    func publish(_ data: Data) {
        guard data.count <= LocalShiftBridge.limit else { return }
        lock.lock(); payload = data
        let launch = !started; started = true; lock.unlock()
        if launch { DispatchQueue.global(qos: .utility).async { self.serve() } }
    }
    private func serve() {
        defer { lock.lock(); started = false; lock.unlock() }
        guard let key = LocalShiftBridge.key(create: true) else {
            NSLog("PayScope bridge: shared keychain unavailable; check signing and entitlements."); return
        }
        let fd = LocalShiftBridge.socketFD(); defer { close(fd) }
        var bound = false
        for port in LocalShiftBridge.ports {
            var a = LocalShiftBridge.address(port)
            let status = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
            if status == 0 { bound = true; break }
        }
        guard bound, listen(fd, 8) == 0 else { NSLog("PayScope bridge: cannot listen."); return }
        while true {
            let client = accept(fd, nil, nil)
            if client < 0 { if errno == EINTR { continue }; return }
            handle(client, key: key)
            close(client)
        }
    }
    private func handle(_ fd: Int32, key: Data) {
        var timeout = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout)))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout)))
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4)
        let nonce = Data(UUID().uuidString.utf8)
        guard LocalShiftBridge.write(fd, data: nonce),
              let signature = LocalShiftBridge.read(fd, count: 32),
              LocalShiftBridge.valid(signature, data: Data("request-v1".utf8) + nonce, key: key) else { return }
        lock.lock(); let value = payload; lock.unlock()
        var size = UInt32(value.count).bigEndian
        let frame = Data(bytes: &size, count: 4) + value
            + LocalShiftBridge.mac(Data("response-v1".utf8) + nonce + value, key: key)
        _ = LocalShiftBridge.write(fd, data: frame)
    }
}
