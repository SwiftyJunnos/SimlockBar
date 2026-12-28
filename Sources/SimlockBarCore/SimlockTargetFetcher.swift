import Foundation

public struct SimlockTargetFetcher: Sendable {
    private let socketClient: SimlockSocketClient
    private let urlSession: URLSession
    private let remoteT3Cache: RemoteT3DatabaseCache

    public init(
        socketClient: SimlockSocketClient = SimlockSocketClient(),
        remoteT3NegativeCacheTTL: TimeInterval = 600
    ) {
        self.socketClient = socketClient
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4
        config.timeoutIntervalForResource = 6
        self.urlSession = URLSession(configuration: config)
        self.remoteT3Cache = RemoteT3DatabaseCache(negativeTTL: remoteT3NegativeCacheTTL)
    }

    public func fetchAll(config: MonitorConfig) async -> MonitorSnapshot {
        let enabledTargets = config.targets.filter(\.isEnabled)
        let results: [TargetStatus] = await withTaskGroup(of: (Int, TargetStatus).self) { group in
            for (index, target) in enabledTargets.enumerated() {
                group.addTask {
                    let status = await self.fetchTarget(target, config: config)
                    return (index, status)
                }
            }
            var collected: [(Int, TargetStatus)] = []
            for await item in group {
                collected.append(item)
            }
            return collected.sorted { $0.0 < $1.0 }.map(\.1)
        }

        return MonitorSnapshot(targets: results, updatedAt: Date())
    }

    public func fetchTarget(
        _ target: TargetConfig,
        config: MonitorConfig,
        bypassRemoteTitleCache: Bool = false
    ) async -> TargetStatus {
        let shortName = MachineNameShortener.shorten(target.name, explicit: target.shortName)
        do {
            let (payload, remoteTitles) = try await fetchPayload(
                for: target,
                bypassRemoteTitleCache: bypassRemoteTitleCache
            )
            let requesterIds = extractRequesterIds(from: payload)
            let resolver = MapBackedTitleResolver.build(
                forRequesterIds: requesterIds,
                t3DatabasePath: config.t3DatabasePath,
                claudeProjectsPath: config.claudeProjectsPath,
                extraT3Titles: remoteTitles
            )
            let normalized = StatusNormalizer.normalize(
                payload: payload,
                target: target,
                resolver: resolver
            )
            return TargetStatus(
                id: target.id,
                name: target.name,
                shortName: shortName,
                kind: target.kind,
                result: normalized
            )
        } catch {
            if target.kind.isLocalManagedDaemon,
               let socketError = error as? SimlockSocketError,
               socketError.isDaemonNotRunning
            {
                return TargetStatus(
                    id: target.id,
                    name: target.name,
                    shortName: shortName,
                    kind: target.kind,
                    result: .offline(
                        message: L10n.string("error.socket.daemon_not_running"),
                        reason: .daemonNotRunning
                    )
                )
            }
            return TargetStatus(
                id: target.id,
                name: target.name,
                shortName: shortName,
                kind: target.kind,
                result: .offline(message: error.localizedDescription)
            )
        }
    }

    private func fetchPayload(
        for target: TargetConfig,
        bypassRemoteTitleCache: Bool
    ) async throws -> (SimlockStatusPayload, [String: T3ThreadLookupResult]) {
        switch target.kind {
        case .localAuto:
            let payload = try await Task.detached(priority: .utility) {
                try self.fetchLocalAuto()
            }.value
            return (payload, [:])

        case .localGateway:
            let payload = try await Task.detached(priority: .utility) {
                try self.socketClient.fetchStatus(socketPath: SimlockSocketClient.defaultGatewaySocketPath)
            }.value
            return (payload, [:])

        case .localWorker:
            let payload = try await Task.detached(priority: .utility) {
                try self.socketClient.fetchStatus(socketPath: SimlockSocketClient.defaultWorkerSocketPath)
            }.value
            return (payload, [:])

        case .socket:
            guard let path = target.socketPath, !path.isEmpty else {
                throw FetchError.misconfigured(L10n.string("error.fetch.empty_socket_path"))
            }
            let payload = try await Task.detached(priority: .utility) {
                try self.socketClient.fetchStatus(socketPath: path)
            }.value
            return (payload, [:])

        case .http:
            let payload = try await fetchHTTP(target: target)
            return (payload, [:])

        case .ssh:
            return try await Task.detached(priority: .utility) {
                try self.fetchSSH(target: target, bypassRemoteTitleCache: bypassRemoteTitleCache)
            }.value
        }
    }

    private func fetchLocalAuto() throws -> SimlockStatusPayload {
        // Prefer gateway when it has connected workers or active fleet queue so multi-worker setups work out of the box.
        if let gatewayPayload = try? socketClient.fetchStatus(socketPath: SimlockSocketClient.defaultGatewaySocketPath) {
            let hasWorkers = !(gatewayPayload.workers ?? []).isEmpty
            let hasFleetQueue = !(gatewayPayload.waiting ?? []).isEmpty
            if hasWorkers || hasFleetQueue {
                return gatewayPayload
            }
            // If gateway has 0 workers, prefer local worker if it is running.
            if let workerPayload = try? socketClient.fetchStatus(socketPath: SimlockSocketClient.defaultWorkerSocketPath) {
                return workerPayload
            }
            return gatewayPayload
        }

        return try socketClient.fetchStatus(socketPath: SimlockSocketClient.defaultWorkerSocketPath)
    }

    private func fetchHTTP(target: TargetConfig) async throws -> SimlockStatusPayload {
        guard var rawURL = target.url?.trimmingCharacters(in: .whitespacesAndNewlines), !rawURL.isEmpty else {
            throw FetchError.misconfigured(L10n.string("error.fetch.missing_url"))
        }
        while rawURL.hasSuffix("/") {
            rawURL.removeLast()
        }
        let endpointString = rawURL.hasSuffix("/v1/status") ? rawURL : "\(rawURL)/v1/status"
        guard let url = URL(string: endpointString) else {
            throw FetchError.misconfigured(L10n.format("error.fetch.invalid_url", endpointString))
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token = target.resolvedToken() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw FetchError.httpFailed(L10n.string("error.fetch.no_http_response"))
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 || http.statusCode == 403 {
                throw FetchError.httpFailed(L10n.format("error.fetch.http_auth_failed", Int32(http.statusCode)))
            }
            throw FetchError.httpFailed("HTTP \(http.statusCode)")
        }
        return try JSONDecoder().decode(SimlockStatusPayload.self, from: data)
    }

    private func fetchSSH(
        target: TargetConfig,
        bypassRemoteTitleCache: Bool
    ) throws -> (SimlockStatusPayload, [String: T3ThreadLookupResult]) {
        guard let host = target.sshHost?.trimmingCharacters(in: .whitespacesAndNewlines), !host.isEmpty else {
            throw FetchError.misconfigured(L10n.string("error.fetch.missing_ssh_host"))
        }

        let subcommand = (target.sshUseGateway == true)
            ? "simlock --gateway status --json"
            : "simlock status --json"
        let remoteShell = "export PATH=\"$HOME/.cache/.bun/bin:$HOME/.local/share/mise/shims:/opt/homebrew/bin:/usr/local/bin:$PATH\"; \(subcommand)"

        let output = try runSSH(host: host, remoteCommand: remoteShell)
        let payload = try JSONDecoder().decode(SimlockStatusPayload.self, from: output)

        var remoteTitles: [String: T3ThreadLookupResult] = [:]
        if target.sshResolveT3Titles == true {
            if bypassRemoteTitleCache {
                remoteT3Cache.clear(host: host)
            }
            if !remoteT3Cache.isMarkedMissing(host: host) {
                let ids = extractRequesterIds(from: payload)
                    .map { RequesterIdParser.parse($0).sessionId }
                    .filter { isSafeSessionId($0) }
                if !ids.isEmpty {
                    switch (try? fetchRemoteT3TitlesViaSSH(host: host, sessionIds: ids)) {
                    case .databaseMissing:
                        remoteT3Cache.markMissing(host: host)
                    case .titles(let map):
                        remoteTitles = map
                    case nil:
                        break
                    }
                }
            }
        }
        return (payload, remoteTitles)
    }

    static let remoteNoDatabaseSentinel = "__SIMLOCKBAR_NO_T3_DB__"

    enum RemoteT3LookupOutput: Equatable {
        case databaseMissing
        case titles([String: T3ThreadLookupResult])
    }

    static func parseRemoteT3Output(_ text: String) -> RemoteT3LookupOutput {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        if lines.count == 1, lines[0].trimmingCharacters(in: .whitespacesAndNewlines) == remoteNoDatabaseSentinel {
            return .databaseMissing
        }
        var map: [String: T3ThreadLookupResult] = [:]
        for line in lines {
            let cols = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            if cols.count == 3 {
                let nativeId = String(cols[0])
                let threadId = String(cols[1])
                let title = String(cols[2]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !nativeId.isEmpty, !title.isEmpty, map[nativeId] == nil {
                    map[nativeId] = T3ThreadLookupResult(threadId: threadId, title: title)
                }
            }
        }
        return .titles(map)
    }

    private func fetchRemoteT3TitlesViaSSH(
        host: String,
        sessionIds: [String]
    ) throws -> RemoteT3LookupOutput {
        let quoted = Array(Set(sessionIds)).map { "'\($0)'" }.joined(separator: ",")
        let sql = "SELECT json_extract(pt.payload_json, '$.nativeThreadRef.nativeId'), t.thread_id, t.title FROM orchestration_v2_projection_provider_threads pt JOIN orchestration_v2_projection_threads t ON t.thread_id = pt.thread_id WHERE json_extract(pt.payload_json, '$.nativeThreadRef.nativeId') IN (\(quoted)) ORDER BY pt.updated_at DESC;"
        let remoteCmd = "DB=\"$HOME/.t3/userdata/statev2.sqlite\"; if [ ! -f \"$DB\" ]; then printf '\(Self.remoteNoDatabaseSentinel)\\n'; else sqlite3 -readonly -separator $'\\t' \"$DB\" \"\(sql)\" 2>/dev/null || true; fi"
        let data = try runSSH(host: host, remoteCommand: remoteCmd)
        guard let text = String(data: data, encoding: .utf8) else { return .titles([:]) }
        return Self.parseRemoteT3Output(text)
    }

    static func sshArguments(host: String, remoteCommand: String) -> [String] {
        [
            "-o", "BatchMode=yes",
            "-o", "StrictHostKeyChecking=accept-new",
            "-o", "ConnectTimeout=4",
            "-o", "ServerAliveInterval=3",
            "--",
            host,
            remoteCommand,
        ]
    }

    static func formatSSHError(stderr: String, exitCode: Int32) -> String {
        let filteredLines = stderr
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("Warning: Permanently added ") }
        let cleaned = filteredLines.joined(separator: "\n")

        if cleaned.contains("REMOTE HOST IDENTIFICATION HAS CHANGED")
            || (cleaned.contains("Host key") && cleaned.contains("has changed"))
        {
            return L10n.string("error.ssh.host_key_changed")
        }
        if cleaned.contains("Host key verification failed") {
            return L10n.string("error.ssh.host_key_verification_failed")
        }
        if cleaned.contains("Permission denied") {
            return L10n.string("error.ssh.auth_failed")
        }
        return cleaned.isEmpty ? L10n.format("error.ssh.exit_code", exitCode) : cleaned
    }

    private func runSSH(host: String, remoteCommand: String) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        process.arguments = Self.sshArguments(host: host, remoteCommand: remoteCommand)
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        try process.run()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let errText = String(data: errData, encoding: .utf8) ?? ""
            throw FetchError.sshFailed(Self.formatSSHError(stderr: errText, exitCode: process.terminationStatus))
        }
        return outData
    }

    private func extractRequesterIds(from payload: SimlockStatusPayload) -> [String] {
        var ids: [String] = []
        ids.append(contentsOf: (payload.leases ?? []).map(\.requesterId))
        ids.append(contentsOf: (payload.waiting ?? []).map(\.requesterId))
        for worker in payload.workers ?? [] {
            ids.append(contentsOf: (worker.leases ?? []).map(\.requesterId))
            ids.append(contentsOf: (worker.waiting ?? []).map(\.requesterId))
        }
        return ids
    }

    private func isSafeSessionId(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 128 && id.allSatisfy { ch in
            ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-" || ch == "_")
        }
    }

    public enum FetchError: Error, LocalizedError {
        case misconfigured(String)
        case httpFailed(String)
        case sshFailed(String)

        public var errorDescription: String? {
            switch self {
            case .misconfigured(let msg): return msg
            case .httpFailed(let msg): return msg
            case .sshFailed(let msg): return msg
            }
        }
    }
}

/// Remembers remote SSH hosts that do not have a T3 database so polling does not open a second SSH call every tick.
final class RemoteT3DatabaseCache: @unchecked Sendable {
    private let lock = NSLock()
    private let negativeTTL: TimeInterval
    private var missingUntilByHost: [String: Date] = [:]

    init(negativeTTL: TimeInterval = 600) {
        self.negativeTTL = negativeTTL
    }

    func isMarkedMissing(host: String, now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let expiry = missingUntilByHost[host] else { return false }
        if now >= expiry {
            missingUntilByHost.removeValue(forKey: host)
            return false
        }
        return true
    }

    func markMissing(host: String, now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        missingUntilByHost[host] = now.addingTimeInterval(negativeTTL)
    }

    func clear(host: String) {
        lock.lock()
        defer { lock.unlock() }
        missingUntilByHost.removeValue(forKey: host)
    }
}
