import Foundation

public struct MonitorConfig: Codable, Equatable, Sendable {
    public var pollIntervalSeconds: Double
    public var consoleURL: String
    public var t3DatabasePath: String?
    public var claudeProjectsPath: String?
    public var targets: [TargetConfig]

    public init(
        pollIntervalSeconds: Double = 5,
        consoleURL: String = "http://127.0.0.1:4700/",
        t3DatabasePath: String? = "~/.t3/userdata/statev2.sqlite",
        claudeProjectsPath: String? = "~/.claude/projects",
        targets: [TargetConfig] = [.defaultLocal]
    ) {
        self.pollIntervalSeconds = max(2, pollIntervalSeconds)
        self.consoleURL = consoleURL
        self.t3DatabasePath = t3DatabasePath
        self.claudeProjectsPath = claudeProjectsPath
        self.targets = targets
    }

    public static var `default`: MonitorConfig { MonitorConfig() }
}

public enum TargetKind: String, Codable, Equatable, Sendable {
    case localAuto = "local-auto"
    case localGateway = "local-gateway"
    case localWorker = "local-worker"
    case socket = "socket"
    case http = "http"
    case ssh = "ssh"
}

public struct TargetConfig: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var shortName: String?
    public var kind: TargetKind
    public var enabled: Bool?

    /// For `socket` kind.
    public var socketPath: String?

    /// For `http` kind (e.g. "http://192.0.2.10:4700").
    public var url: String?
    public var token: String?
    public var tokenFile: String?

    /// For `ssh` kind (e.g. "user@build-mac").
    public var sshHost: String?
    public var sshUseGateway: Bool?
    public var sshResolveT3Titles: Bool?

    public var isEnabled: Bool {
        enabled ?? true
    }

    public init(
        id: String,
        name: String,
        shortName: String? = nil,
        kind: TargetKind,
        enabled: Bool? = true,
        socketPath: String? = nil,
        url: String? = nil,
        token: String? = nil,
        tokenFile: String? = nil,
        sshHost: String? = nil,
        sshUseGateway: Bool? = nil,
        sshResolveT3Titles: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.shortName = shortName
        self.kind = kind
        self.enabled = enabled
        self.socketPath = socketPath
        self.url = url
        self.token = token
        self.tokenFile = tokenFile
        self.sshHost = sshHost
        self.sshUseGateway = sshUseGateway
        self.sshResolveT3Titles = sshResolveT3Titles
    }

    public static var defaultLocal: TargetConfig {
        TargetConfig(
            id: "local",
            name: L10n.string("config.default_local_name"),
            shortName: nil,
            kind: .localAuto,
            enabled: true
        )
    }

    public func resolvedToken() -> String? {
        if let token, !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return token.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let tokenFile {
            let expanded = PathExpander.expand(tokenFile)
            if let contents = try? String(contentsOfFile: expanded, encoding: .utf8) {
                let trimmed = contents.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
        }
        return nil
    }
}

public enum PathExpander {
    public static func expand(_ path: String) -> String {
        if path == "~" {
            return FileManager.default.homeDirectoryForCurrentUser.path
        }
        if path.hasPrefix("~/") {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            return home + String(path.dropFirst(1))
        }
        return path
    }
}

public enum ConfigStore {
    public static var defaultDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("simlock-menubar", isDirectory: true)
    }

    public static var defaultConfigURL: URL {
        defaultDirectoryURL.appendingPathComponent("config.json")
    }

    public static func loadOrCreate(at url: URL = defaultConfigURL) -> (config: MonitorConfig, warning: String?) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try? writeStarterConfig(to: url)
            return (.default, nil)
        }

        do {
            let data = try Data(contentsOf: url)
            let decoder = JSONDecoder()
            var config = try decoder.decode(MonitorConfig.self, from: data)
            if config.pollIntervalSeconds < 2 {
                config.pollIntervalSeconds = 2
            }
            if config.targets.isEmpty {
                config.targets = [.defaultLocal]
            }
            return (config, nil)
        } catch {
            return (.default, L10n.format("config.parse_error", url.lastPathComponent, error.localizedDescription))
        }
    }

    public static func save(_ config: MonitorConfig, to url: URL = defaultConfigURL) throws {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        var sanitized = config
        if sanitized.pollIntervalSeconds < 2 {
            sanitized.pollIntervalSeconds = 2
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(sanitized)
        try data.write(to: url, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public static func writeStarterConfig(to url: URL = defaultConfigURL) throws {
        try save(.default, to: url)
    }
}
