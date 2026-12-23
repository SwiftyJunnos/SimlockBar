import Foundation

/// Wire-level Decodable models aligned with Simlock's `status-schemas.d.ts`.
/// Optional fields are decoded defensively so minor Simlock schema updates do not break monitoring.
public struct SimlockStatusPayload: Decodable, Sendable {
    public let daemon: WireDaemonInfo?
    public let host: WireHostFacts?
    public let load: WireHostLoad?
    public let capacity: WireCapacity?
    public let devices: [WireDevice]?
    public let leases: [WireLease]?
    public let waiting: [WireWaitingRequest]?
    public let queueDepth: Int?
    public let workers: [WireWorkerView]?
}

public struct WireDaemonInfo: Decodable, Sendable {
    public let health: String?
    public let mode: String?
    public let version: String?
}

public struct WireHostFacts: Decodable, Sendable {
    public let os: String?
    public let osVersion: String?
    public let arch: String?
}

public struct WireHostLoad: Decodable, Sendable {
    public let ageMs: Double?
    public let readAt: Double?
    public let cpu: WireCpuLoad?
    public let memory: WireMemoryLoad?
    public let disk: WireDiskLoad?
}

public struct WireCpuLoad: Decodable, Sendable {
    public let busyPercent: Double
    public let cores: Int
    public let limited: Bool?
}

public struct WireMemoryLoad: Decodable, Sendable {
    public let totalBytes: Double
    public let availableBytes: Double
    public let swapUsedBytes: Double?
    public let pressure: String?
    public let limited: Bool?
}

public struct WireDiskLoad: Decodable, Sendable {
    public let freeBytes: Double
    public let totalBytes: Double
}

public struct WireCapacity: Decodable, Sendable {
    public let ios: WirePlatformCapacity?
    public let android: WirePlatformCapacity?
    public let global: WireGlobalCapacity?
    public let ramBudget: WireRamBudget?
    public let memoryPressure: WireMemoryPressure?
}

public struct WirePlatformCapacity: Decodable, Sendable {
    public let running: Int
    public let maxRunning: Int
    public let reserved: Int?
    public let limit: Int?
    public let used: Int?
    public let warm: Int?
}

public struct WireGlobalCapacity: Decodable, Sendable {
    public let running: Int
    public let maxRunning: Int
    public let reserved: Int?
    public let overLimit: Bool?
    public let warm: Int?
}

public struct WireRamBudget: Decodable, Sendable {
    public let limitBytes: Double
    public let usedBytes: Double
    public let overLimit: Bool?
}

public struct WireMemoryPressure: Decodable, Sendable {
    public let step: String
    public let since: Double?
}

public struct WireDevice: Decodable, Sendable {
    public let id: String
    public let spec: WireDeviceSpec?
    public let state: String?
    public let physical: Bool?
    public let mode: String?
    public let workerId: String?
}

public struct WireDeviceSpec: Decodable, Sendable {
    public let platform: String?
    public let model: String?
    public let osVersion: String?
    public let physical: Bool?
}

public struct WireLease: Decodable, Sendable {
    public let id: String
    public let deviceId: String
    public let requesterId: String
    public let ownerId: String?
    public let grantedAt: Double
    public let ttlMs: Double?
    public let ttlDeadline: Double?
    public let lastRenewedAt: Double?
    public let lastUsedAt: Double?
    public let label: String?
    public let runId: String?
    public let workerId: String?
    public let worker: WireLeaseWorkerRef?
}

public struct WireLeaseWorkerRef: Decodable, Sendable {
    public let id: String
    public let label: String?
}

public struct WireWaitingRequest: Decodable, Sendable {
    public let id: String
    public let requesterId: String
    public let spec: WireWaitingSpec?
    public let createdAt: Double
    public let stage: String?
    public let queuePosition: Int?
    public let reason: String?
    public let workerId: String?
}

public struct WireWaitingSpec: Decodable, Sendable {
    public let platform: String?
    public let model: String?
    public let osVersion: String?
    public let mode: String?
    public let baseline: String?
    public let physical: Bool?
}

public struct WireWorkerView: Decodable, Sendable {
    public let id: String
    public let label: String?
    public let connection: String?
    public let drained: Bool?
    public let health: String?
    public let version: String?
    public let capacity: WireCapacity?
    public let load: WireHostLoad?
    public let devices: [WireDevice]?
    public let leases: [WireLease]?
    public let waiting: [WireWaitingRequest]?
    public let queueDepth: Int?
}
