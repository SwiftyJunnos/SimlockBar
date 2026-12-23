import AppKit
import Combine
import Foundation
import ServiceManagement
import SimlockBarCore

enum ConnectionTestResult: Equatable {
    case success(String)
    case failure(String)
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

    private let isLive: Bool
    private let fetcher = SimlockTargetFetcher()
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
    func showSample(snapshot: MonitorSnapshot, config: MonitorConfig? = nil) {
        self.snapshot = snapshot
        self.now = snapshot.updatedAt
        if let config { self.config = config }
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
        return "\(DurationFormatter.formatElapsed(from: updatedAt, to: now)) 전 정보"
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
            self.configWarning = "설정 저장 실패: \(error.localizedDescription)"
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
                return .success("연결됨 · 연결된 워커 없음")
            }
            let running = machines.reduce(0) { $0 + $1.capacity.running }
            let maxRunning = machines.reduce(0) { $0 + $1.capacity.maxRunning }
            let queued = machines.reduce(0) { $0 + $1.queue.count } + gatewayQueue.count
            var parts = ["연결됨"]
            if machines.count > 1 { parts.append("워커 \(machines.count)대") }
            parts.append("\(maxRunning)개 중 \(running)개 리스 중")
            if queued > 0 { parts.append("대기 \(queued)") }
            return .success(parts.joined(separator: " · "))
        case .offline(let message):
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
            loginItemError = "자동 실행 설정 실패: \(error.localizedDescription)"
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

    func quit() {
        NSApplication.shared.terminate(nil)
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
    }

    private static func readLoginItemEnabled() -> Bool {
        SMAppService.mainApp.status == .enabled
    }
}
