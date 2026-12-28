import Foundation

public extension TargetKind {
    /// True for targets pointing at this Mac's default Simlock home (`~/.simlock`).
    var isLocalManagedDaemon: Bool {
        switch self {
        case .localAuto, .localGateway, .localWorker:
            return true
        case .socket, .http, .ssh:
            return false
        }
    }
}

public enum LocalDaemonRole: String, Equatable, Sendable {
    case gateway
    case worker

    public var launchAgentLabel: String {
        "com.callstack.simlock.\(rawValue)"
    }

    public func arguments(for action: LocalDaemonAction) -> [String] {
        switch self {
        case .gateway:
            return ["--gateway", "daemon", action.rawValue]
        case .worker:
            return ["daemon", action.rawValue]
        }
    }

    public func shellCommand(for action: LocalDaemonAction) -> String {
        (["simlock"] + arguments(for: action)).joined(separator: " ")
    }
}

public enum LocalDaemonAction: String, Equatable, Sendable {
    case start
    case install
}

public struct LocalDaemonEnvironmentStatus: Equatable, Sendable {
    public let cliPath: String?
    public let roles: [LocalDaemonRole]
    public let servicesInstalled: Bool

    public init(cliPath: String?, roles: [LocalDaemonRole], servicesInstalled: Bool) {
        self.cliPath = cliPath
        self.roles = roles
        self.servicesInstalled = servicesInstalled
    }

    public var isCLIAvailable: Bool {
        cliPath != nil
    }

    public func displayCommand(for action: LocalDaemonAction) -> String {
        let effectiveRoles = roles.isEmpty ? [.worker] : roles
        return effectiveRoles.map { $0.shellCommand(for: action) }.joined(separator: " && ")
    }
}

public enum LocalDaemonControlError: Error, LocalizedError, Equatable {
    case unsupportedTarget
    case cliNotFound
    case commandFailed(String)
    case timedOut

    public var errorDescription: String? {
        switch self {
        case .unsupportedTarget:
            return L10n.string("error.daemon_control.cli_not_found")
        case .cliNotFound:
            return L10n.string("error.daemon_control.cli_not_found")
        case .commandFailed(let detail):
            return detail
        case .timedOut:
            return L10n.string("error.daemon_control.timed_out")
        }
    }
}

/// Discovers the local `simlock` CLI and runs explicit user-triggered daemon start/install commands.
public struct LocalSimlockDaemonController: Sendable {
    public let homeDirectory: URL
    public let timeoutSeconds: TimeInterval

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        timeoutSeconds: TimeInterval = 30
    ) {
        self.homeDirectory = homeDirectory
        self.timeoutSeconds = timeoutSeconds
    }

    public var defaultSimlockHome: URL {
        homeDirectory.appendingPathComponent(".simlock", isDirectory: true)
    }

    public var defaultLaunchAgentsDirectory: URL {
        homeDirectory
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("LaunchAgents", isDirectory: true)
    }

    public func inspect(
        for kind: TargetKind,
        simlockHome: URL? = nil,
        launchAgentsDirectory: URL? = nil,
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment
    ) -> LocalDaemonEnvironmentStatus {
        let home = simlockHome ?? defaultSimlockHome
        let launchAgents = launchAgentsDirectory ?? defaultLaunchAgentsDirectory
        let roles = Self.rolesToManage(for: kind, simlockHome: home)
        let searchDirs = Self.searchDirectories(homeDirectory: homeDirectory, baseEnvironment: baseEnvironment)
        let cliPath = Self.findCLI(in: searchDirs)
        let installed = Self.areServicesInstalled(roles: roles, launchAgentsDirectory: launchAgents)
        return LocalDaemonEnvironmentStatus(cliPath: cliPath, roles: roles, servicesInstalled: installed)
    }

    /// Decides which local daemon role(s) correspond to a target kind.
    /// For `.localAuto`, gateway is started before worker when a local gateway config/instance already exists.
    public static func rolesToManage(for kind: TargetKind, simlockHome: URL) -> [LocalDaemonRole] {
        switch kind {
        case .localWorker:
            return [.worker]
        case .localGateway:
            return [.gateway]
        case .localAuto:
            let fm = FileManager.default
            let gatewayDir = simlockHome.appendingPathComponent("gateway", isDirectory: true)
            let hasGateway = fm.fileExists(atPath: gatewayDir.appendingPathComponent("config.json").path)
                || fm.fileExists(atPath: gatewayDir.appendingPathComponent("instance.json").path)
            let hasWorker = fm.fileExists(atPath: simlockHome.appendingPathComponent("config.json").path)
                || fm.fileExists(atPath: simlockHome.appendingPathComponent("instance.json").path)

            if hasGateway && hasWorker {
                return [.gateway, .worker]
            }
            if hasGateway {
                return [.gateway]
            }
            return [.worker]
        case .socket, .http, .ssh:
            return []
        }
    }

    public static func areServicesInstalled(
        roles: [LocalDaemonRole],
        launchAgentsDirectory: URL
    ) -> Bool {
        guard !roles.isEmpty else { return false }
        let fm = FileManager.default
        return roles.allSatisfy { role in
            let plistURL = launchAgentsDirectory.appendingPathComponent("\(role.launchAgentLabel).plist")
            return fm.fileExists(atPath: plistURL.path)
        }
    }

    public static func searchDirectories(
        homeDirectory: URL,
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String] {
        let home = homeDirectory.path
        var candidates: [String] = []

        if let envPath = baseEnvironment["PATH"], !envPath.isEmpty {
            candidates.append(contentsOf: envPath.split(separator: ":").map(String.init))
        }

        candidates.append(contentsOf: [
            "\(home)/.cache/.bun/bin",
            "\(home)/.bun/bin",
            "\(home)/.local/share/mise/shims",
            "\(home)/.local/share/mise/installs/node/latest/bin",
            "\(home)/.volta/bin",
            "\(home)/.asdf/shims",
            "\(home)/.fnm/current/bin",
            "\(home)/.nvm/current/bin",
            "\(home)/Library/pnpm",
            "\(home)/.pnpm",
            "\(home)/.local/bin",
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin",
        ])

        // Support nvm installations that do not maintain a `~/.nvm/current` symlink.
        let nvmVersionsURL = homeDirectory
            .appendingPathComponent(".nvm", isDirectory: true)
            .appendingPathComponent("versions", isDirectory: true)
            .appendingPathComponent("node", isDirectory: true)
        if let versions = try? FileManager.default.contentsOfDirectory(atPath: nvmVersionsURL.path) {
            let sorted = versions.sorted { $0.localizedStandardCompare($1) == .orderedDescending }
            for version in sorted {
                candidates.append(nvmVersionsURL.appendingPathComponent(version).appendingPathComponent("bin").path)
            }
        }

        var seen = Set<String>()
        return candidates.filter { dir in
            guard !dir.isEmpty else { return false }
            return seen.insert(dir).inserted
        }
    }

    public static func findCLI(in searchDirectories: [String]) -> String? {
        let fm = FileManager.default
        for directory in searchDirectories {
            let candidate = (directory as NSString).appendingPathComponent("simlock")
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: candidate, isDirectory: &isDir),
               !isDir.boolValue,
               fm.isExecutableFile(atPath: candidate)
            {
                return candidate
            }
        }
        return nil
    }

    public func run(
        action: LocalDaemonAction,
        for kind: TargetKind,
        simlockHome: URL? = nil,
        cliPathOverride: String? = nil,
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment
    ) throws {
        let home = simlockHome ?? defaultSimlockHome
        let roles = Self.rolesToManage(for: kind, simlockHome: home)
        guard !roles.isEmpty else {
            throw LocalDaemonControlError.unsupportedTarget
        }

        let searchDirs = Self.searchDirectories(homeDirectory: homeDirectory, baseEnvironment: baseEnvironment)
        guard let executablePath = cliPathOverride ?? Self.findCLI(in: searchDirs) else {
            throw LocalDaemonControlError.cliNotFound
        }

        var environment = baseEnvironment
        let executableDir = (executablePath as NSString).deletingLastPathComponent
        var pathParts = [executableDir] + searchDirs
        var seen = Set<String>()
        pathParts = pathParts.filter { !$0.isEmpty && seen.insert($0).inserted }
        environment["PATH"] = pathParts.joined(separator: ":")
        if environment["HOME"] == nil {
            environment["HOME"] = homeDirectory.path
        }

        for role in roles {
            try execute(
                executablePath: executablePath,
                arguments: role.arguments(for: action),
                environment: environment
            )
        }
    }

    private func execute(
        executablePath: String,
        arguments: [String],
        environment: [String: String]
    ) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.environment = environment

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let outCollector = PipeCollector()
        let errCollector = PipeCollector()

        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
            } else {
                outCollector.append(data)
            }
        }
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
            } else {
                errCollector.append(data)
            }
        }

        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            exited.signal()
        }

        try process.run()

        let waitResult = exited.wait(timeout: .now() + timeoutSeconds)
        if waitResult == .timedOut {
            process.terminate()
            _ = exited.wait(timeout: .now() + 2)
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            throw LocalDaemonControlError.timedOut
        }

        outPipe.fileHandleForReading.readabilityHandler = nil
        errPipe.fileHandleForReading.readabilityHandler = nil
        outCollector.append(outPipe.fileHandleForReading.readDataToEndOfFile())
        errCollector.append(errPipe.fileHandleForReading.readDataToEndOfFile())

        guard process.terminationStatus == 0 else {
            let errText = String(data: errCollector.data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let outText = String(data: outCollector.data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let raw = !errText.isEmpty ? errText : outText
            let firstLine = raw
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first(where: { !$0.isEmpty })
            let message = firstLine ?? L10n.format("error.daemon_control.exit_code", process.terminationStatus)
            throw LocalDaemonControlError.commandFailed(message)
        }
    }
}

private final class PipeCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()

    func append(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        lock.lock()
        storage.append(chunk)
        lock.unlock()
    }

    var data: Data {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}
