import AppKit
import Combine
import Foundation
import ServiceManagement
import SimlockBarCore

enum ConnectionTestResult: Equatable {
    case success(String)
    case failure(String)
}

enum LocalDaemonActionState: Equatable {
    case idle
    case running(LocalDaemonAction)
    case failed(String)
}

@MainActor
final class MonitorViewModel: ObservableObject {
    @Published private(set) var snapshot: MonitorSnapshot?
    /// True only for a refresh the user asked for. Background polls stay silent.
    @Published private(set) var isRefreshing: Bool = false
    @Published private(set) var config: MonitorConfig
    @Published private(set) var configWarning: String?
    @Published private(set) var now: Date = Date()
    @Published private(set) var copiedItemID: String?
    @Published private(set) var launchAtLogin: Bool = false
    @Published private(set) var loginItemError: String?
    @Published private(set) var localDaemonStates: [String: LocalDaemonActionState] = [:]
    @Published private(set) var localDaemonEnvironments: [String: LocalDaemonEnvironmentStatus] = [:]

    private let isLive: Bool
    private let fetcher = SimlockTargetFetcher()
    private let daemonController = LocalSimlockDaemonController()
    private var pollTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?
    private var clearCopiedTask: Task<Void, Never>?

    init(autoStartPolling: Bool = true) {
        self.isLive = autoStartPolling
        let loaded = ConfigStore.loadOrCreate()
        self.config = loaded.config
        self.configWarning = loaded.warning
        self.launchAtLogin = Self.readLoginItemEnabled()
        if autoStartPolling {
            startPolling()
        }
    }

    func fetchOnceForSnapshot() async {
        let result = await fetcher.fetchAll(config: config)
        self.snapshot = result
        self.now = Date()
    }

    #if DEBUG
    /// Fills the views with fixed data so that every state can be captured without a real Simlock fleet.
    func showSample(
        snapshot: MonitorSnapshot,
        config: MonitorConfig? = nil,
        localDaemonEnvironments: [String: LocalDaemonEnvironmentStatus] = [:],
        localDaemonStates: [String: LocalDaemonActionState] = [:]
    ) {
        self.snapshot = snapshot
        self.now = snapshot.updatedAt
        if let config { self.config = config }
        self.localDaemonEnvironments = localDaemonEnvironments
        self.localDaemonStates = localDaemonStates
    }
    #endif

    deinit {
        pollTask?.cancel()
        tickTask?.cancel()
        clearCopiedTask?.cancel()
    }

    var menuBarTitle: String {
        MenuBarFormatter.format(snapshot: snapshot)
    }

    var menuBarSymbolName: String {
        guard let snapshot else { return "iphone.gen3" }
        if snapshot.allMachines.isEmpty && snapshot.offlineTargetCount > 0 {
            return "exclamationmark.triangle.fill"
        }
        if snapshot.totalQueued > 0 {
            return "hourglass.circle.fill"
        }
        return "iphone.gen3"
    }

    /// Text for data that is older than the poll interval explains, or nil while it is fresh.
    var staleNotice: String? {
        guard let updatedAt = snapshot?.updatedAt else { return nil }
        let threshold = max(15, config.pollIntervalSeconds * 3)
        guard now.timeIntervalSince(updatedAt) > threshold else { return nil }
        return L10n.format("popover.stale_notice", DurationFormatter.formatElapsed(from: updatedAt, to: now))
    }

    func setPopoverVisible(_ visible: Bool) {
        tickTask?.cancel()
        tickTask = nil
        guard isLive else { return }

        if visible {
            now = Date()
            Task { [weak self] in await self?.poll() }
            tickTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard !Task.isCancelled else { break }
                    self?.now = Date()
                }
            }
        }
    }

    func refreshNow() {
        guard !isRefreshing else { return }
        isRefreshing = true
        Task { [weak self] in
            await self?.poll()
            self?.isRefreshing = false
        }
    }

    func updateConfig(_ change: (inout MonitorConfig) -> Void) {
        var updated = config
        change(&updated)
        guard updated != config else { return }
        saveConfig(updated)
    }

    private func saveConfig(_ newConfig: MonitorConfig) {
        var sanitized = newConfig
        if sanitized.pollIntervalSeconds < 2 {
            sanitized.pollIntervalSeconds = 2
        }
        do {
            try ConfigStore.save(sanitized)
            self.config = sanitized
            self.configWarning = nil
            startPolling()
        } catch {
            self.configWarning = L10n.format("config.save_error", error.localizedDescription)
        }
    }

    func upsertTarget(_ target: TargetConfig) {
        updateConfig { config in
            if let index = config.targets.firstIndex(where: { $0.id == target.id }) {
                config.targets[index] = target
            } else {
                config.targets.append(target)
            }
        }
    }

    func deleteTarget(id: String) {
        updateConfig { $0.targets.removeAll { $0.id == id } }
    }

    func setTargetEnabled(id: String, enabled: Bool) {
        updateConfig { config in
            guard let index = config.targets.firstIndex(where: { $0.id == id }) else { return }
            config.targets[index].enabled = enabled
        }
    }

    func moveTarget(id: String, direction: Int) {
        updateConfig { config in
            guard let index = config.targets.firstIndex(where: { $0.id == id }) else { return }
            let destination = index + direction
            guard config.targets.indices.contains(destination) else { return }
            config.targets.swapAt(index, destination)
        }
    }

    func testConnection(for target: TargetConfig) async -> ConnectionTestResult {
        var enabledDraft = target
        enabledDraft.enabled = true
        return Self.connectionSummary(
            of: await fetcher.fetchTarget(enabledDraft, config: config, bypassRemoteTitleCache: true)
        )
    }

    /// The latest polled state of a target, or nil when it is disabled or not polled yet.
    func liveConnection(for target: TargetConfig) -> ConnectionTestResult? {
        guard target.isEnabled else { return nil }
        return snapshot?.targets.first { $0.id == target.id }.map(Self.connectionSummary)
    }

    private static func connectionSummary(of status: TargetStatus) -> ConnectionTestResult {
        switch status.result {
        case .online(let machines, let gatewayQueue, _):
            if machines.isEmpty {
                return .success(L10n.string("connection.connected_no_workers"))
            }
            let running = machines.reduce(0) { $0 + $1.capacity.running }
            let maxRunning = machines.reduce(0) { $0 + $1.capacity.maxRunning }
            let queued = machines.reduce(0) { $0 + $1.queue.count } + gatewayQueue.count
            var parts = [L10n.string("connection.connected")]
            if machines.count > 1 {
                parts.append(L10n.format("connection.worker_count", Int64(machines.count)))
            }
            parts.append(L10n.format("popover.machine.leased_summary", Int64(running), Int64(maxRunning)))
            if queued > 0 {
                parts.append(L10n.format("popover.machine.queue_title", Int64(queued)))
            }
            return .success(parts.joined(separator: " · "))
        case .offline(let message, _):
            return .failure(message)
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        loginItemError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = Self.readLoginItemEnabled()
        } catch {
            launchAtLogin = Self.readLoginItemEnabled()
            loginItemError = L10n.format("login_item.error", error.localizedDescription)
        }
    }

    func openConsole() {
        if let url = URL(string: config.consoleURL) {
            NSWorkspace.shared.open(url)
        }
    }

    func revealConfigInFinder() {
        let url = ConfigStore.defaultConfigURL
        if !FileManager.default.fileExists(atPath: url.path) {
            try? ConfigStore.writeStarterConfig(to: url)
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func copyToClipboard(_ text: String, itemID: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        copiedItemID = itemID
        clearCopiedTask?.cancel()
        clearCopiedTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            self?.copiedItemID = nil
        }
    }

    func localDaemonEnvironment(for target: TargetStatus) -> LocalDaemonEnvironmentStatus? {
        guard target.kind.isLocalManagedDaemon else { return nil }
        return localDaemonEnvironments[target.id] ?? daemonController.inspect(for: target.kind)
    }

    func localDaemonActionState(for target: TargetStatus) -> LocalDaemonActionState {
        localDaemonStates[target.id] ?? .idle
    }

    func runLocalDaemonAction(_ action: LocalDaemonAction, for target: TargetStatus) {
        guard target.kind.isLocalManagedDaemon else { return }
        if case .running = localDaemonStates[target.id] { return }

        localDaemonStates[target.id] = .running(action)
        let controller = daemonController
        let kind = target.kind
        let targetId = target.id

        Task { [weak self] in
            do {
                try await Task.detached(priority: .userInitiated) {
                    try controller.run(action: action, for: kind)
                }.value
                guard let self else { return }
                self.localDaemonStates[targetId] = .idle
                self.localDaemonEnvironments[targetId] = controller.inspect(for: kind)
                await self.poll()
                if self.needsPostStartFollowUpPoll(for: targetId) {
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    guard !Task.isCancelled else { return }
                    await self.poll()
                }
            } catch {
                guard let self else { return }
                self.localDaemonStates[targetId] = .failed(error.localizedDescription)
                self.localDaemonEnvironments[targetId] = controller.inspect(for: kind)
            }
        }
    }

    func quit() {
        NSApplication.shared.terminate(nil)
    }

    private func needsPostStartFollowUpPoll(for targetId: String) -> Bool {
        guard let target = snapshot?.targets.first(where: { $0.id == targetId }) else { return false }
        switch target.result {
        case .offline:
            return true
        case .online(let machines, _, _):
            return machines.isEmpty
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                await self.poll()
                let intervalNs = UInt64(max(2.0, self.config.pollIntervalSeconds) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: intervalNs)
            }
        }
    }

    private func poll() async {
        let requested = config
        let result = await fetcher.fetchAll(config: requested)
        // The settings can change during a slow fetch. Its result then describes the old targets.
        guard requested == config else { return }
        snapshot = result
        now = Date()
        reconcileLocalDaemonState(with: result)
    }

    private func reconcileLocalDaemonState(with snapshot: MonitorSnapshot) {
        for target in snapshot.targets where target.kind.isLocalManagedDaemon {
            switch target.result {
            case .online:
                if case .failed = localDaemonStates[target.id] {
                    localDaemonStates[target.id] = .idle
                }
            case .offline(_, let reason):
                if reason == .daemonNotRunning {
                    localDaemonEnvironments[target.id] = daemonController.inspect(for: target.kind)
                }
            }
        }
    }

    private static func readLoginItemEnabled() -> Bool {
        SMAppService.mainApp.status == .enabled
    }
}
