import Foundation

public enum SessionTitleSource: String, Equatable, Sendable {
    case t3Thread
    case claudeSession
    case label
    case requesterId
}

public struct ResolvedSession: Equatable, Sendable {
    public let displayTitle: String
    public let source: SessionTitleSource
    public let requesterId: String
    public let threadId: String?
    public let agentKind: String?

    public init(
        displayTitle: String,
        source: SessionTitleSource,
        requesterId: String,
        threadId: String? = nil,
        agentKind: String? = nil
    ) {
        self.displayTitle = displayTitle
        self.source = source
        self.requesterId = requesterId
        self.threadId = threadId
        self.agentKind = agentKind
    }
}

public enum MachineConnectionState: String, Equatable, Sendable {
    case connected
    case disconnected
    case incompatible
}

public enum MemoryPressureLevel: String, Equatable, Sendable {
    case normal
    case warn
    case critical
}

public struct PlatformQuota: Equatable, Sendable {
    public let running: Int
    public let maxRunning: Int

    public init(running: Int, maxRunning: Int) {
        self.running = running
        self.maxRunning = maxRunning
    }
}

public struct CapacitySummary: Equatable, Sendable {
    public let running: Int
    public let maxRunning: Int
    public let ios: PlatformQuota?
    public let android: PlatformQuota?

    public init(
        running: Int,
        maxRunning: Int,
        ios: PlatformQuota? = nil,
        android: PlatformQuota? = nil
    ) {
        self.running = running
        self.maxRunning = maxRunning
        self.ios = ios
        self.android = android
    }

    public var isFull: Bool {
        maxRunning > 0 && running >= maxRunning
    }
}

public struct LoadSummary: Equatable, Sendable {
    public let cpuPercent: Double?
    public let cpuCores: Int?
    public let availableMemoryGiB: Double?
    public let totalMemoryGiB: Double?
    public let pressure: MemoryPressureLevel
    public let memoryPressureStep: String?

    public init(
        cpuPercent: Double? = nil,
        cpuCores: Int? = nil,
        availableMemoryGiB: Double? = nil,
        totalMemoryGiB: Double? = nil,
        pressure: MemoryPressureLevel = .normal,
        memoryPressureStep: String? = nil
    ) {
        self.cpuPercent = cpuPercent
        self.cpuCores = cpuCores
        self.availableMemoryGiB = availableMemoryGiB
        self.totalMemoryGiB = totalMemoryGiB
        self.pressure = pressure
        self.memoryPressureStep = memoryPressureStep
    }

    public var hasPressureWarning: Bool {
        pressure != .normal || (memoryPressureStep != nil && memoryPressureStep != "none")
    }
}

public struct LeaseInfo: Identifiable, Equatable, Sendable {
    public let id: String
    public let deviceId: String
    public let platform: String
    public let deviceModel: String
    public let osVersion: String?
    public let mode: String?
    public let label: String?
    public let session: ResolvedSession
    public let grantedAt: Date
    public let ttlDeadline: Date?
    public let lastUsedAt: Date?

    public init(
        id: String,
        deviceId: String,
        platform: String,
        deviceModel: String,
        osVersion: String?,
        mode: String?,
        label: String?,
        session: ResolvedSession,
        grantedAt: Date,
        ttlDeadline: Date?,
        lastUsedAt: Date?
    ) {
        self.id = id
        self.deviceId = deviceId
        self.platform = platform
        self.deviceModel = deviceModel
        self.osVersion = osVersion
        self.mode = mode
        self.label = label
        self.session = session
        self.grantedAt = grantedAt
        self.ttlDeadline = ttlDeadline
        self.lastUsedAt = lastUsedAt
    }

    /// Shows the Simlock `--label` as a secondary tag only when it adds new info beyond the resolved title.
    public var secondaryLabel: String? {
        guard let label, !label.isEmpty else { return nil }
        if session.source == .label || session.displayTitle == label {
            return nil
        }
        return label
    }

    /// A live agent keeps renewing its lease, so the TTL only matters once it is about to run out.
    public func expiryNotice(at now: Date) -> String? {
        guard let ttlDeadline else { return nil }
        let remaining = ttlDeadline.timeIntervalSince(now)
        if remaining <= 0 { return L10n.string("lease.expiring_soon") }
        guard remaining <= 5 * 60 else { return nil }
        return L10n.format("lease.expires_in", DurationFormatter.formatRemaining(until: ttlDeadline, from: now))
    }
}

public struct QueueInfo: Identifiable, Equatable, Sendable {
    public let id: String
    public let position: Int?
    public let platform: String
    public let requestedModel: String
    public let osVersion: String?
    public let session: ResolvedSession
    public let createdAt: Date
    public let stage: String
    public let reasonCode: String?
    public let workerName: String?

    public init(
        id: String,
        position: Int?,
        platform: String,
        requestedModel: String,
        osVersion: String?,
        session: ResolvedSession,
        createdAt: Date,
        stage: String,
        reasonCode: String?,
        workerName: String?
    ) {
        self.id = id
        self.position = position
        self.platform = platform
        self.requestedModel = requestedModel
        self.osVersion = osVersion
        self.session = session
        self.createdAt = createdAt
        self.stage = stage
        self.reasonCode = reasonCode
        self.workerName = workerName
    }

    public var localizedReason: String? {
        guard let reasonCode else { return nil }
        switch reasonCode {
        case "global-running-limit":
            return L10n.string("queue.reason.global_running_limit")
        case "platform-running-limit":
            return L10n.string("queue.reason.platform_running_limit")
        case "device-limit":
            return L10n.string("queue.reason.device_limit")
        case "memory-pressure":
            return L10n.string("queue.reason.memory_pressure")
        case "ram-budget":
            return L10n.string("queue.reason.ram_budget")
        case "no-free-physical":
            return L10n.string("queue.reason.no_free_physical")
        case "behind-earlier-request":
            return L10n.string("queue.reason.behind_earlier_request")
        case "waiting-for-device":
            return L10n.string("queue.reason.waiting_for_device")
        default:
            return reasonCode
        }
    }
}

public struct MachineNode: Identifiable, Equatable, Sendable {
    public let id: String
    public let targetId: String
    public let name: String
    public let shortName: String
    public let connection: MachineConnectionState
    public let drained: Bool
    public let version: String?
    public let capacity: CapacitySummary
    public let load: LoadSummary?
    public let leases: [LeaseInfo]
    public let queue: [QueueInfo]

    public init(
        id: String,
        targetId: String,
        name: String,
        shortName: String,
        connection: MachineConnectionState,
        drained: Bool,
        version: String?,
        capacity: CapacitySummary,
        load: LoadSummary?,
        leases: [LeaseInfo],
        queue: [QueueInfo]
    ) {
        self.id = id
        self.targetId = targetId
        self.name = name
        self.shortName = shortName
        self.connection = connection
        self.drained = drained
        self.version = version
        self.capacity = capacity
        self.load = load
        self.leases = leases
        self.queue = queue
    }
}

public enum OfflineReason: Equatable, Sendable {
    case daemonNotRunning
    case other
}

public enum TargetFetchResult: Equatable, Sendable {
    case online(machines: [MachineNode], gatewayQueue: [QueueInfo], daemonMode: String?)
    case offline(message: String, reason: OfflineReason = .other)
}

public struct TargetStatus: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let shortName: String
    public let kind: TargetKind
    public let result: TargetFetchResult

    public init(
        id: String,
        name: String,
        shortName: String,
        kind: TargetKind,
        result: TargetFetchResult
    ) {
        self.id = id
        self.name = name
        self.shortName = shortName
        self.kind = kind
        self.result = result
    }
}

public struct MonitorSnapshot: Equatable, Sendable {
    public let targets: [TargetStatus]
    public let updatedAt: Date

    public init(targets: [TargetStatus], updatedAt: Date) {
        self.targets = targets
        self.updatedAt = updatedAt
    }

    public var allMachines: [MachineNode] {
        targets.flatMap { target -> [MachineNode] in
            if case .online(let machines, _, _) = target.result {
                return machines
            }
            return []
        }
    }

    public var gatewayQueues: [QueueInfo] {
        targets.flatMap { target -> [QueueInfo] in
            if case .online(_, let queue, _) = target.result {
                return queue
            }
            return []
        }
    }

    public var totalRunning: Int {
        allMachines.reduce(0) { $0 + $1.capacity.running }
    }

    public var totalMaxRunning: Int {
        allMachines.reduce(0) { $0 + $1.capacity.maxRunning }
    }

    public var totalQueued: Int {
        let machineQueued = allMachines.reduce(0) { $0 + $1.queue.count }
        return machineQueued + gatewayQueues.count
    }

    public var offlineTargetCount: Int {
        targets.filter {
            if case .offline = $0.result { return true }
            return false
        }.count
    }

    public var hasMemoryPressureWarning: Bool {
        allMachines.contains { $0.load?.hasPressureWarning == true }
    }

    public var hasAnyIssue: Bool {
        offlineTargetCount > 0 || allMachines.contains { $0.connection != .connected }
    }
}

public enum MachineNameShortener {
    public static func shorten(_ rawName: String, explicit: String? = nil) -> String {
        if let explicit, !explicit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return explicit.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.contains("macbook air") || lower == "air" {
            return "Air"
        }
        if lower.contains("macbook pro") || lower == "mbp" {
            return "Pro"
        }
        if lower.contains("mac mini") {
            return "Mini"
        }
        if lower.contains("mac studio") {
            return "Studio"
        }
        if lower.contains("imac") {
            return "iMac"
        }

        if let first = trimmed.split(whereSeparator: { $0.isWhitespace || $0 == "." }).first {
            let token = String(first)
            return token.count <= 10 ? token : String(token.prefix(10))
        }
        return trimmed.isEmpty ? "Host" : String(trimmed.prefix(10))
    }
}

public enum DurationFormatter {
    public static func formatElapsed(from start: Date, to now: Date) -> String {
        let totalSeconds = max(0, Int(now.timeIntervalSince(start)))
        let days = totalSeconds / 86_400
        let hours = (totalSeconds % 86_400) / 3_600
        let minutes = (totalSeconds % 3_600) / 60
        let seconds = totalSeconds % 60

        if days > 0 {
            return L10n.format("duration.days_hours", Int64(days), Int64(hours))
        }
        if hours > 0 {
            return L10n.format("duration.hours_minutes", Int64(hours), Int64(minutes))
        }
        if minutes > 0 {
            return L10n.format("duration.minutes", Int64(minutes))
        }
        return L10n.format("duration.seconds", Int64(seconds))
    }

    public static func formatRemaining(until deadline: Date, from now: Date) -> String {
        let remainingSeconds = Int(deadline.timeIntervalSince(now))
        if remainingSeconds <= 0 {
            return L10n.string("lease.expiring_soon")
        }
        let hours = remainingSeconds / 3_600
        let minutes = (remainingSeconds % 3_600) / 60
        let seconds = remainingSeconds % 60

        if hours > 0 {
            return L10n.format("duration.hours_minutes", Int64(hours), Int64(minutes))
        }
        if minutes > 0 {
            return L10n.format("duration.minutes", Int64(minutes))
        }
        return L10n.format("duration.seconds", Int64(seconds))
    }
}

public enum MenuBarFormatter {
    public static func format(snapshot: MonitorSnapshot?) -> String {
        guard let snapshot else { return "..." }

        let machines = snapshot.allMachines
        let queued = snapshot.totalQueued

        if machines.isEmpty {
            if snapshot.offlineTargetCount > 0 {
                return L10n.string("menu.offline")
            }
            return "0/0"
        }

        let base: String
        if machines.count == 1, snapshot.offlineTargetCount == 0 {
            let m = machines[0]
            base = "\(m.capacity.running)/\(m.capacity.maxRunning)"
        } else if machines.count <= 3 {
            base = machines.map { m in
                if m.connection != .connected {
                    return "\(m.shortName) !"
                }
                return "\(m.shortName) \(m.capacity.running)/\(m.capacity.maxRunning)"
            }.joined(separator: " · ")
        } else {
            base = L10n.format(
                "menu.aggregate_machines",
                Int64(snapshot.totalRunning),
                Int64(snapshot.totalMaxRunning),
                Int64(machines.count)
            )
        }

        var parts = [base]
        if queued > 0 {
            parts.append("Q\(queued)")
        }
        if snapshot.offlineTargetCount > 0 && machines.count > 0 {
            parts.append("!\(snapshot.offlineTargetCount)")
        }
        return parts.joined(separator: " · ")
    }
}

public enum StatusNormalizer {
    public static func normalize(
        payload: SimlockStatusPayload,
        target: TargetConfig,
        resolver: SessionTitleResolving
    ) -> TargetFetchResult {
        if let workers = payload.workers, !workers.isEmpty {
            return normalizeGateway(payload: payload, workers: workers, target: target, resolver: resolver)
        }
        return normalizeSingleWorker(payload: payload, target: target, resolver: resolver)
    }

    private static func normalizeGateway(
        payload: SimlockStatusPayload,
        workers: [WireWorkerView],
        target: TargetConfig,
        resolver: SessionTitleResolving
    ) -> TargetFetchResult {
        let topDevicesById = Dictionary(
            (payload.devices ?? []).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let topLeasesById = Dictionary(
            (payload.leases ?? []).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var seenWaitingIds = Set<String>()
        var nodes: [MachineNode] = []

        for worker in workers {
            let workerDevicesById = Dictionary(
                (worker.devices ?? []).map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first }
            ).merging(topDevicesById) { workerDev, _ in workerDev }

            let workerLeases = (worker.leases ?? []).map { lease in
                mapLease(
                    lease,
                    gatewayLease: topLeasesById[lease.id],
                    devicesById: workerDevicesById,
                    resolver: resolver
                )
            }.sorted { $0.grantedAt < $1.grantedAt }

            let workerName = worker.label?.isEmpty == false ? worker.label! : worker.id
            let workerQueue = (worker.waiting ?? []).compactMap { req -> QueueInfo? in
                guard seenWaitingIds.insert(req.id).inserted else { return nil }
                return mapWaiting(req, workerName: workerName, resolver: resolver)
            }.sorted { ($0.position ?? Int.max, $0.createdAt) < ($1.position ?? Int.max, $1.createdAt) }

            let explicitShort = workers.count == 1 ? target.shortName : nil
            let node = MachineNode(
                id: "\(target.id)::\(worker.id)",
                targetId: target.id,
                name: workerName,
                shortName: MachineNameShortener.shorten(workerName, explicit: explicitShort),
                connection: parseConnection(worker.connection),
                drained: worker.drained ?? false,
                version: worker.version,
                capacity: mapCapacity(worker.capacity, fallbackLeaseCount: workerLeases.count),
                load: mapLoad(worker.load, capacity: worker.capacity),
                leases: workerLeases,
                queue: workerQueue
            )
            nodes.append(node)
        }

        let workerNameById = Dictionary(
            workers.map { ($0.id, $0.label?.isEmpty == false ? $0.label! : $0.id) },
            uniquingKeysWith: { first, _ in first }
        )

        let gatewayQueue = (payload.waiting ?? []).compactMap { req -> QueueInfo? in
            guard seenWaitingIds.insert(req.id).inserted else { return nil }
            let assignedWorker = req.workerId.flatMap { workerNameById[$0] }
            return mapWaiting(req, workerName: assignedWorker, resolver: resolver)
        }.sorted { ($0.position ?? Int.max, $0.createdAt) < ($1.position ?? Int.max, $1.createdAt) }

        return .online(machines: nodes, gatewayQueue: gatewayQueue, daemonMode: payload.daemon?.mode ?? "gateway")
    }

    private static func normalizeSingleWorker(
        payload: SimlockStatusPayload,
        target: TargetConfig,
        resolver: SessionTitleResolving
    ) -> TargetFetchResult {
        let devicesById = Dictionary(
            (payload.devices ?? []).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        let leases = (payload.leases ?? []).map { lease in
            mapLease(lease, devicesById: devicesById, resolver: resolver)
        }.sorted { $0.grantedAt < $1.grantedAt }

        var seenWaitingIds = Set<String>()
        let queue = (payload.waiting ?? []).compactMap { req -> QueueInfo? in
            guard seenWaitingIds.insert(req.id).inserted else { return nil }
            return mapWaiting(req, workerName: nil, resolver: resolver)
        }.sorted { ($0.position ?? Int.max, $0.createdAt) < ($1.position ?? Int.max, $1.createdAt) }

        let machineName = target.name
        let node = MachineNode(
            id: target.id,
            targetId: target.id,
            name: machineName,
            shortName: MachineNameShortener.shorten(machineName, explicit: target.shortName),
            connection: payload.daemon?.health == "failed" ? .disconnected : .connected,
            drained: false,
            version: payload.daemon?.version,
            capacity: mapCapacity(payload.capacity, fallbackLeaseCount: leases.count),
            load: mapLoad(payload.load, capacity: payload.capacity),
            leases: leases,
            queue: queue
        )

        return .online(machines: [node], gatewayQueue: [], daemonMode: payload.daemon?.mode ?? "worker")
    }

    private static func mapLease(
        _ lease: WireLease,
        gatewayLease: WireLease? = nil,
        devicesById: [String: WireDevice],
        resolver: SessionTitleResolving
    ) -> LeaseInfo {
        let device = devicesById[lease.deviceId]
        let platform = device?.spec?.platform ?? "unknown"
        let model = device?.spec?.model ?? lease.deviceId
        // Gateway leases carry the original requesterId/label before worker `gw:<gateway-id>:` wrapping.
        let effectiveRequesterId: String
        if let gatewayRequesterId = gatewayLease?.requesterId, !gatewayRequesterId.isEmpty {
            effectiveRequesterId = gatewayRequesterId
        } else {
            effectiveRequesterId = lease.requesterId
        }
        let effectiveLabel = lease.label ?? gatewayLease?.label
        let effectiveRunId = lease.runId ?? gatewayLease?.runId
        let session = resolver.resolve(
            requesterId: effectiveRequesterId,
            label: effectiveLabel,
            runId: effectiveRunId
        )

        return LeaseInfo(
            id: lease.id,
            deviceId: lease.deviceId,
            platform: platform,
            deviceModel: model,
            osVersion: device?.spec?.osVersion,
            mode: device?.mode,
            label: effectiveLabel,
            session: session,
            grantedAt: Date(timeIntervalSince1970: lease.grantedAt / 1000.0),
            ttlDeadline: lease.ttlDeadline.map { Date(timeIntervalSince1970: $0 / 1000.0) },
            lastUsedAt: lease.lastUsedAt.map { Date(timeIntervalSince1970: $0 / 1000.0) }
        )
    }

    private static func mapWaiting(
        _ req: WireWaitingRequest,
        workerName: String?,
        resolver: SessionTitleResolving
    ) -> QueueInfo {
        let session = resolver.resolve(requesterId: req.requesterId, label: nil)
        let platform = req.spec?.platform ?? "unknown"
        let model = req.spec?.model ?? req.spec?.baseline ?? platform.uppercased()

        return QueueInfo(
            id: req.id,
            position: req.queuePosition,
            platform: platform,
            requestedModel: model,
            osVersion: req.spec?.osVersion,
            session: session,
            createdAt: Date(timeIntervalSince1970: req.createdAt / 1000.0),
            stage: req.stage ?? "queued",
            reasonCode: req.reason,
            workerName: workerName
        )
    }

    private static func mapCapacity(_ cap: WireCapacity?, fallbackLeaseCount: Int) -> CapacitySummary {
        let running = cap?.global?.running ?? fallbackLeaseCount
        let maxRunning = cap?.global?.maxRunning ?? max(running, 0)
        let ios = cap?.ios.map { PlatformQuota(running: $0.running, maxRunning: $0.maxRunning) }
        let android = cap?.android.map { PlatformQuota(running: $0.running, maxRunning: $0.maxRunning) }
        return CapacitySummary(running: running, maxRunning: maxRunning, ios: ios, android: android)
    }

    private static func mapLoad(_ load: WireHostLoad?, capacity: WireCapacity?) -> LoadSummary? {
        guard load != nil || capacity?.memoryPressure != nil else { return nil }
        let gib = 1024.0 * 1024.0 * 1024.0
        let pressure: MemoryPressureLevel
        switch load?.memory?.pressure {
        case "critical": pressure = .critical
        case "warn": pressure = .warn
        default: pressure = .normal
        }
        return LoadSummary(
            cpuPercent: load?.cpu?.busyPercent,
            cpuCores: load?.cpu?.cores,
            availableMemoryGiB: load?.memory.map { $0.availableBytes / gib },
            totalMemoryGiB: load?.memory.map { $0.totalBytes / gib },
            pressure: pressure,
            memoryPressureStep: capacity?.memoryPressure?.step
        )
    }

    private static func parseConnection(_ raw: String?) -> MachineConnectionState {
        switch raw {
        case "disconnected": return .disconnected
        case "incompatible": return .incompatible
        default: return .connected
        }
    }
}
