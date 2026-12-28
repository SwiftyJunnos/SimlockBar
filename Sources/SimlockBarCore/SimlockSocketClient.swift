import Darwin
import Foundation

public enum SimlockSocketError: Error, LocalizedError {
    case socketNotFound(String)
    case socketCreateFailed(Int32)
    case connectFailed(String, Int32)
    case writeFailed(Int32)
    case readFailed(Int32)
    case unexpectedEOF
    case invalidFrame(String)
    case daemonError(code: String, message: String)

    public var isDaemonNotRunning: Bool {
        switch self {
        case .socketNotFound:
            return true
        case .connectFailed(_, let err):
            return err == ECONNREFUSED || err == ENOENT
        default:
            return false
        }
    }

    public var errorDescription: String? {
        switch self {
        case .socketNotFound(let path):
            return L10n.format("error.socket.not_found", path)
        case .socketCreateFailed(let err):
            return L10n.format("error.socket.create_failed", err)
        case .connectFailed(let path, let err):
            if err == ECONNREFUSED || err == ENOENT {
                return L10n.string("error.socket.daemon_not_running")
            }
            return L10n.format("error.socket.connect_failed", path, err)
        case .writeFailed(let err):
            return L10n.format("error.socket.write_failed", err)
        case .readFailed(let err):
            return L10n.format("error.socket.read_failed", err)
        case .unexpectedEOF:
            return L10n.string("error.socket.unexpected_eof")
        case .invalidFrame(let detail):
            return L10n.format("error.socket.invalid_frame", detail)
        case .daemonError(let code, let message):
            return "\(code): \(message)"
        }
    }
}

/// Pure POSIX Unix domain socket client speaking Simlock's NDJSON daemon protocol (`hello` -> `status.get`).
/// Zero Node.js subprocess overhead (~2ms round-trip) and auto-negotiates protocol versions on mismatch.
public struct SimlockSocketClient: Sendable {
    public static let defaultGatewaySocketPath = "~/.simlock/gateway/daemon.sock"
    public static let defaultWorkerSocketPath = "~/.simlock/daemon.sock"
    public static let defaultProtocolVersion = 130

    private let timeoutSeconds: Int

    public init(timeoutSeconds: Int = 3) {
        self.timeoutSeconds = timeoutSeconds
    }

    public func fetchStatus(socketPath: String) throws -> SimlockStatusPayload {
        let expanded = PathExpander.expand(socketPath)
        guard FileManager.default.fileExists(atPath: expanded) else {
            throw SimlockSocketError.socketNotFound(expanded)
        }

        let adminToken = readSiblingAdminToken(forSocketPath: expanded)

        do {
            return try performStatusRoundTrip(
                socketPath: expanded,
                protocolRange: (min: Self.defaultProtocolVersion, max: Self.defaultProtocolVersion),
                credential: adminToken
            )
        } catch let NegotiationRetry.retry(minVer, maxVer) {
            return try performStatusRoundTrip(
                socketPath: expanded,
                protocolRange: (min: minVer, max: maxVer),
                credential: adminToken
            )
        } catch SimlockSocketError.daemonError(let code, _) where code == "ADMIN_AUTHENTICATION_FAILED" && adminToken != nil {
            // Fall back to agent role if admin.token is stale/unreadable.
            return try performStatusRoundTrip(
                socketPath: expanded,
                protocolRange: (min: Self.defaultProtocolVersion, max: Self.defaultProtocolVersion),
                credential: nil
            )
        }
    }

    private func readSiblingAdminToken(forSocketPath socketPath: String) -> String? {
        let dir = (socketPath as NSString).deletingLastPathComponent
        let tokenPath = (dir as NSString).appendingPathComponent("admin.token")
        guard let raw = try? String(contentsOfFile: tokenPath, encoding: .utf8) else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private enum NegotiationRetry: Error {
        case retry(min: Int, max: Int)
    }

    private func performStatusRoundTrip(
        socketPath: String,
        protocolRange: (min: Int, max: Int),
        credential: String?
    ) throws -> SimlockStatusPayload {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw SimlockSocketError.socketCreateFailed(errno)
        }
        defer { Darwin.close(fd) }

        var tv = timeval(tv_sec: timeoutSeconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxPathLen = MemoryLayout.size(ofValue: addr.sun_path)
        let pathBytes = Array(socketPath.utf8CString)
        guard pathBytes.count <= maxPathLen else {
            throw SimlockSocketError.invalidFrame("Socket path too long")
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for (i, byte) in pathBytes.enumerated() {
                buf[i] = UInt8(bitPattern: byte)
            }
        }

        let connectResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                Darwin.connect(fd, sockaddrPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connectResult == 0 else {
            throw SimlockSocketError.connectFailed(socketPath, errno)
        }

        var buffer = Data()

        // 1. Send `hello` handshake (with local admin.token when available so all leases & queues are visible).
        var helloPayload: [String: Any] = [
            "clientVersion": "1.0.0",
            "protocolVersion": protocolRange.max,
            "protocolRange": [
                "min": protocolRange.min,
                "max": protocolRange.max,
            ],
        ]
        if let credential {
            helloPayload["credential"] = credential
        }
        let helloFrame: [String: Any] = [
            "id": 1,
            "type": "hello",
            "payload": helloPayload,
        ]
        try writeJSONLine(fd: fd, object: helloFrame)
        let helloLine = try readLine(fd: fd, buffer: &buffer)
        try validateHelloResponse(helloLine)

        // 2. Send `status.get`.
        let statusFrame: [String: Any] = [
            "id": 2,
            "type": "status.get",
            "payload": [String: Any](),
        ]
        try writeJSONLine(fd: fd, object: statusFrame)

        // Skip any asynchronous push frames until we receive response id == 2.
        for _ in 0..<16 {
            let lineData = try readLine(fd: fd, buffer: &buffer)
            guard let json = try JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                throw SimlockSocketError.invalidFrame("Non-object JSON line")
            }
            if json["push"] != nil {
                continue
            }
            if let id = json["id"] as? Int, id != 2 {
                continue
            }
            if json["ok"] as? Bool == true, let payloadObj = json["payload"] {
                let payloadData = try JSONSerialization.data(withJSONObject: payloadObj)
                return try JSONDecoder().decode(SimlockStatusPayload.self, from: payloadData)
            }
            if let errObj = json["error"] as? [String: Any] {
                let code = errObj["code"] as? String ?? "ERROR"
                let message = errObj["message"] as? String ?? "Unknown error"
                throw SimlockSocketError.daemonError(code: code, message: message)
            }
            throw SimlockSocketError.invalidFrame("Unexpected status.get reply")
        }

        throw SimlockSocketError.invalidFrame("Too many push frames before status.get reply")
    }

    private func validateHelloResponse(_ lineData: Data) throws {
        guard let json = try JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
            throw SimlockSocketError.invalidFrame("Malformed hello response")
        }
        if json["ok"] as? Bool == true {
            return
        }
        if let errObj = json["error"] as? [String: Any] {
            let code = errObj["code"] as? String ?? "HELLO_ERROR"
            let message = errObj["message"] as? String ?? "Handshake failed"
            if code == "PROTOCOL_VERSION_UNSUPPORTED",
               let details = errObj["details"] as? [String: Any],
               let daemonRange = details["daemon"] as? [String: Any],
               let minVer = daemonRange["min"] as? Int,
               let maxVer = daemonRange["max"] as? Int {
                throw NegotiationRetry.retry(min: minVer, max: maxVer)
            }
            throw SimlockSocketError.daemonError(code: code, message: message)
        }
        throw SimlockSocketError.invalidFrame("Unknown hello reply")
    }

    private func writeJSONLine(fd: Int32, object: [String: Any]) throws {
        var data = try JSONSerialization.data(withJSONObject: object)
        data.append(0x0A) // '\n'

        try data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var totalSent = 0
            while totalSent < data.count {
                let sent = Darwin.send(fd, base.advanced(by: totalSent), data.count - totalSent, 0)
                if sent <= 0 {
                    throw SimlockSocketError.writeFailed(errno)
                }
                totalSent += sent
            }
        }
    }

    private func readLine(fd: Int32, buffer: inout Data) throws -> Data {
        var chunk = [UInt8](repeating: 0, count: 16_384)
        while true {
            if let newlineIdx = buffer.firstIndex(of: 0x0A) {
                let line = buffer.prefix(upTo: newlineIdx)
                buffer.removeSubrange(...newlineIdx)
                return Data(line)
            }

            let bytesRead = Darwin.recv(fd, &chunk, chunk.count, 0)
            if bytesRead > 0 {
                buffer.append(contentsOf: chunk[0..<bytesRead])
                if buffer.count > 16 * 1024 * 1024 {
                    throw SimlockSocketError.invalidFrame("Response exceeded 16 MiB limit")
                }
            } else if bytesRead == 0 {
                throw SimlockSocketError.unexpectedEOF
            } else {
                throw SimlockSocketError.readFailed(errno)
            }
        }
    }
}
