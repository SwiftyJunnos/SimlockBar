#if DEBUG
import Foundation
import SimlockBarCore

/// Fixed data for the states that one real Mac rarely shows at the same time.
struct SampleData {
    let name: String
    let snapshot: MonitorSnapshot
    let config: MonitorConfig
    var pendingUpdate: AppUpdater.PendingUpdate?
    var localDaemonEnvironments: [String: LocalDaemonEnvironmentStatus] = [:]
    var localDaemonStates: [String: LocalDaemonActionState] = [:]

    static let all = [fleet, idle, crowded, offlineLocal, offlineNoCLI]

    private static let now = Date()

    private static let fleet = SampleData(
        name: "fleet",
        snapshot: snapshot(
            machines: [
                machine(
                    "Sample MacBook Air", running: 2, max: 2, ios: 1, android: 1, cpu: 97, memory: 3.7, pressure: .warn,
                    leases: [
                        lease("a", "결제 화면 접근성 개선", device: "iPhone 17 Pro", label: "checkout accessibility tests", minutes: 38, ttl: 14),
                        lease("b", "안드로이드 알림 권한 요청 흐름을 온보딩 뒤로 옮기고 회귀 테스트 추가하기", platform: "android", device: "Pixel 9", minutes: 84, ttl: 3),
                    ],
                    queue: [
                        request("c", "프로필 편집 화면", device: "iPhone 17", minutes: 10, position: 1, reason: "global-running-limit"),
                        request("d", "다크 모드 색상 점검", device: "iPhone 17 Pro", minutes: 2, position: 2, reason: "behind-earlier-request"),
                    ]
                ),
                machine("Sample MacBook Pro", running: 1, max: 4, ios: 1, android: 0, cpu: 22, memory: 21.4, leases: [
                    lease("e", "검색 결과 정렬 버그", device: "iPhone 17", minutes: 0, ttl: 15),
                ]),
            ],
            offline: "연결 시간이 초과되었습니다. (http://100.0.0.1:4700)"
        ),
        config: config
    )

    private static let idle = SampleData(
        name: "idle",
        snapshot: snapshot(machines: [
            machine("Sample MacBook Air", running: 0, max: 2, ios: 0, android: 0, cpu: 8, memory: 9.2),
        ]),
        config: config,
        pendingUpdate: .readyToInstall(version: "1.1.0", install: {})
    )

    private static let crowded = SampleData(
        name: "crowded",
        snapshot: snapshot(machines: (1...4).map { number in
            machine(
                "Sample Mac mini \(number)", running: 3, max: 16, ios: 3, android: 0, cpu: 60, memory: 12,
                leases: (1...3).map { lease("\(number)-\($0)", "세션 \(number)-\($0)", device: "iPhone 17", minutes: 5 * $0, ttl: 14) }
            )
        }),
        config: config,
        pendingUpdate: .needsConfirmation(version: "1.1.0")
    )

    private static let offlineLocal = SampleData(
        name: "offline-local",
        snapshot: MonitorSnapshot(
            targets: [
                TargetStatus(
                    id: "local",
                    name: TargetConfig.defaultLocal.name,
                    shortName: "Pro",
                    kind: .localAuto,
                    result: .offline(
                        message: L10n.string("error.socket.daemon_not_running"),
                        reason: .daemonNotRunning
                    )
                ),
                TargetStatus(
                    id: "ssh",
                    name: "Macbook Air",
                    shortName: "Air",
                    kind: .ssh,
                    result: .online(
                        machines: [
                            machine(
                                "Macbook Air", running: 1, max: 2, ios: 1, android: 0, cpu: 42, memory: 7.8,
                                leases: [
                                    lease("contract", "contract", device: "iPhone 18 Pro", minutes: 0, ttl: 15),
                                ]
                            ),
                        ],
                        gatewayQueue: [],
                        daemonMode: "worker"
                    )
                ),
            ],
            updatedAt: now
        ),
        config: config,
        localDaemonEnvironments: [
            "local": LocalDaemonEnvironmentStatus(
                cliPath: "/Users/sample/.cache/.bun/bin/simlock",
                roles: [.gateway, .worker],
                servicesInstalled: false
            ),
        ]
    )

    private static let offlineNoCLI = SampleData(
        name: "offline-no-cli",
        snapshot: MonitorSnapshot(
            targets: [
                TargetStatus(
                    id: "local",
                    name: TargetConfig.defaultLocal.name,
                    shortName: "Pro",
                    kind: .localWorker,
                    result: .offline(
                        message: L10n.string("error.socket.daemon_not_running"),
                        reason: .daemonNotRunning
                    )
                ),
            ],
            updatedAt: now
        ),
        config: config,
        localDaemonEnvironments: [
            "local": LocalDaemonEnvironmentStatus(
                cliPath: nil,
                roles: [.worker],
                servicesInstalled: false
            ),
        ]
    )

    private static let config = MonitorConfig(targets: [
        .defaultLocal,
        TargetConfig(id: "http", name: "Sample Mac mini", shortName: "Mini", kind: .http, url: "http://100.0.0.1:4700"),
        TargetConfig(id: "ssh", name: "Sample Mac Studio", kind: .ssh, enabled: false, sshHost: "user@100.0.0.2"),
    ])

    private static func snapshot(machines: [MachineNode], offline: String? = nil) -> MonitorSnapshot {
        var targets = [
            TargetStatus(
                id: "local", name: TargetConfig.defaultLocal.name, shortName: "Air", kind: .localAuto,
                result: .online(machines: machines, gatewayQueue: [], daemonMode: "gateway")
            ),
        ]
        if let offline {
            targets.append(
                TargetStatus(id: "http", name: "Sample Mac mini", shortName: "Mini", kind: .http, result: .offline(message: offline))
            )
        }
        return MonitorSnapshot(targets: targets, updatedAt: now)
    }

    private static func machine(
        _ name: String, running: Int, max: Int, ios: Int, android: Int, cpu: Double, memory: Double,
        pressure: MemoryPressureLevel = .normal, leases: [LeaseInfo] = [], queue: [QueueInfo] = []
    ) -> MachineNode {
        MachineNode(
            id: name, targetId: "local", name: name, shortName: name, connection: .connected, drained: false, version: nil,
            capacity: CapacitySummary(
                running: running, maxRunning: max,
                ios: PlatformQuota(running: ios, maxRunning: 4), android: PlatformQuota(running: android, maxRunning: 2)
            ),
            load: LoadSummary(cpuPercent: cpu, availableMemoryGiB: memory, pressure: pressure),
            leases: leases, queue: queue
        )
    }

    private static func lease(
        _ id: String, _ title: String, platform: String = "ios", device: String, label: String? = nil, minutes: Int, ttl: Int
    ) -> LeaseInfo {
        LeaseInfo(
            id: id, deviceId: id, platform: platform, deviceModel: device, osVersion: platform == "ios" ? "27.0" : "36",
            mode: "slim", label: label, session: session(title),
            grantedAt: now.addingTimeInterval(TimeInterval(-60 * minutes - 12)),
            ttlDeadline: now.addingTimeInterval(TimeInterval(60 * ttl)), lastUsedAt: nil
        )
    }

    private static func request(
        _ id: String, _ title: String, device: String, minutes: Int, position: Int, reason: String
    ) -> QueueInfo {
        QueueInfo(
            id: id, position: position, platform: "ios", requestedModel: device, osVersion: nil, session: session(title),
            createdAt: now.addingTimeInterval(TimeInterval(-60 * minutes)), stage: "queued", reasonCode: reason, workerName: nil
        )
    }

    private static func session(_ title: String) -> ResolvedSession {
        ResolvedSession(displayTitle: title, source: .t3Thread, requesterId: title)
    }
}
#endif
