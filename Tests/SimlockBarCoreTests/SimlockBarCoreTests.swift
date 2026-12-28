import Foundation
import SQLite3
import XCTest
@testable import SimlockBarCore

final class SimlockBarCoreTests: XCTestCase {
    func testGatewayNormalizationMergesAndDeduplicatesQueuesAndResolvesTitles() throws {
        let json = """
        {
          "daemon": { "health": "running", "mode": "gateway", "version": "0.12.0" },
          "waiting": [
            {
              "id": "req_worker_dup",
              "requesterId": "claude-code:00000000-0000-4000-8000-000000000002",
              "spec": { "platform": "ios", "model": "iPhone 17 Pro" },
              "createdAt": 1797943084000,
              "stage": "queued",
              "queuePosition": 1,
              "reason": "global-running-limit",
              "workerId": "w1"
            },
            {
              "id": "req_fleet_only",
              "requesterId": "claude-code:fleet-session-1",
              "spec": { "platform": "android", "model": "Pixel 9" },
              "createdAt": 1797943200000,
              "stage": "queued",
              "queuePosition": 2,
              "reason": "memory-pressure"
            }
          ],
          "workers": [
            {
              "id": "w1",
              "label": "Sample MacBook Air",
              "connection": "connected",
              "drained": false,
              "version": "0.12.0",
              "capacity": {
                "global": { "running": 2, "maxRunning": 2 },
                "ios": { "running": 2, "maxRunning": 4 },
                "android": { "running": 0, "maxRunning": 2 },
                "memoryPressure": { "step": "warming-paused" }
              },
              "load": {
                "cpu": { "busyPercent": 73.2, "cores": 8 },
                "memory": { "totalBytes": 17179869184, "availableBytes": 5368709120, "pressure": "warn" }
              },
              "devices": [
                {
                  "id": "dev_1",
                  "spec": { "platform": "ios", "model": "iPhone 17", "osVersion": "27.0" },
                  "state": "leased",
                  "mode": "full"
                }
              ],
              "leases": [
                {
                  "id": "lse_1",
                  "deviceId": "dev_1",
                  "requesterId": "claude-code:00000000-0000-4000-8000-000000000001",
                  "grantedAt": 1797939069000,
                  "ttlDeadline": 1797944771000,
                  "label": "checkout accessibility tests"
                }
              ],
              "waiting": [
                {
                  "id": "req_worker_dup",
                  "requesterId": "claude-code:00000000-0000-4000-8000-000000000002",
                  "spec": { "platform": "ios", "model": "iPhone 17 Pro" },
                  "createdAt": 1797943084000,
                  "stage": "queued",
                  "queuePosition": 1,
                  "reason": "global-running-limit"
                }
              ]
            },
            {
              "id": "w2",
              "label": "Sample MacBook Pro",
              "connection": "connected",
              "drained": false,
              "version": "0.12.0",
              "capacity": {
                "global": { "running": 1, "maxRunning": 4 }
              },
              "devices": [],
              "leases": [],
              "waiting": []
            }
          ]
        }
        """

        let payload = try JSONDecoder().decode(SimlockStatusPayload.self, from: Data(json.utf8))
        let resolver = MapBackedTitleResolver(
            t3Titles: [
                "00000000-0000-4000-8000-000000000001": T3ThreadLookupResult(threadId: "t1", title: "결제 화면 접근성 개선"),
                "00000000-0000-4000-8000-000000000002": T3ThreadLookupResult(threadId: "t2", title: "프로필 편집 화면"),
            ]
        )

        let result = StatusNormalizer.normalize(payload: payload, target: .defaultLocal, resolver: resolver)
        guard case .online(let machines, let gatewayQueue, let mode) = result else {
            return XCTFail("Expected online result")
        }

        XCTAssertEqual(mode, "gateway")
        XCTAssertEqual(machines.count, 2)
        XCTAssertEqual(machines[0].shortName, "Air")
        XCTAssertEqual(machines[1].shortName, "Pro")
        XCTAssertEqual(machines[0].capacity.running, 2)
        XCTAssertEqual(machines[0].capacity.maxRunning, 2)
        XCTAssertTrue(machines[0].load?.hasPressureWarning == true)

        XCTAssertEqual(machines[0].leases.count, 1)
        XCTAssertEqual(machines[0].leases[0].session.displayTitle, "결제 화면 접근성 개선")
        XCTAssertEqual(machines[0].leases[0].secondaryLabel, "checkout accessibility tests")
        XCTAssertEqual(machines[0].leases[0].deviceModel, "iPhone 17")
        XCTAssertEqual(machines[0].leases[0].osVersion, "27.0")
        XCTAssertEqual(machines[0].leases[0].mode, "full")

        // Deduplicated: `req_worker_dup` appears on worker 0 only, not repeated in gatewayQueue.
        XCTAssertEqual(machines[0].queue.count, 1)
        XCTAssertEqual(machines[0].queue[0].session.displayTitle, "프로필 편집 화면")
        L10n.withLanguage("ko") {
            XCTAssertEqual(machines[0].queue[0].localizedReason, "전역 실행 한도")
        }

        XCTAssertEqual(gatewayQueue.count, 1)
        XCTAssertEqual(gatewayQueue[0].id, "req_fleet_only")
        L10n.withLanguage("ko") {
            XCTAssertEqual(gatewayQueue[0].localizedReason, "메모리 압박")
        }

        let snapshot = MonitorSnapshot(
            targets: [TargetStatus(id: "local", name: "이 Mac", shortName: "Air", kind: .localAuto, result: result)],
            updatedAt: Date()
        )
        XCTAssertEqual(snapshot.totalRunning, 3)
        XCTAssertEqual(snapshot.totalMaxRunning, 6)
        XCTAssertEqual(snapshot.totalQueued, 2)
        XCTAssertEqual(MenuBarFormatter.format(snapshot: snapshot), "Air 2/2 · Pro 1/4 · Q2")
    }

    func testT3SQLiteAndClaudeTranscriptResolutionPriority() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("simlockbar-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        // 1. Create a real SQLite DB matching T3 statev2.sqlite tables.
        let dbPath = tmpDir.appendingPathComponent("statev2.sqlite").path
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbPath, &db), SQLITE_OK)
        defer { sqlite3_close(db) }

        let setupSQL = """
        CREATE TABLE orchestration_v2_projection_threads (
            thread_id TEXT PRIMARY KEY,
            title TEXT NOT NULL
        );
        CREATE TABLE orchestration_v2_projection_provider_threads (
            provider_thread_id TEXT PRIMARY KEY,
            thread_id TEXT,
            updated_at TEXT NOT NULL,
            payload_json TEXT NOT NULL
        );
        INSERT INTO orchestration_v2_projection_threads (thread_id, title)
            VALUES ('thr-1', '검색 결과 정렬 버그');
        INSERT INTO orchestration_v2_projection_provider_threads (provider_thread_id, thread_id, updated_at, payload_json)
            VALUES ('pt-1', 'thr-1', '2026-12-22T12:00:00Z', '{"nativeThreadRef":{"nativeId":"sess-t3-123"}}');
        """
        XCTAssertEqual(sqlite3_exec(db, setupSQL, nil, nil, nil), SQLITE_OK)

        // 2. Create a Claude transcript JSONL fallback fixture.
        let claudeProjDir = tmpDir.appendingPathComponent("claude-projects/-Users-test-proj", isDirectory: true)
        try FileManager.default.createDirectory(at: claudeProjDir, withIntermediateDirectories: true)
        let jsonl = """
        {"type":"user","message":{"role":"user","content":"Fix login screen layout"}}
        {"type":"custom-title","customTitle":"로그인 화면 레이아웃 수정"}
        """
        try jsonl.write(
            to: claudeProjDir.appendingPathComponent("sess-claude-456.jsonl"),
            atomically: true,
            encoding: .utf8
        )

        let resolver = MapBackedTitleResolver.build(
            forRequesterIds: [
                "claude-code:sess-t3-123",
                "claude-code:sess-claude-456",
                "claude-code:sess-label-only",
                "codex:12345678-aaaa-bbbb",
            ],
            t3DatabasePath: dbPath,
            claudeProjectsPath: tmpDir.appendingPathComponent("claude-projects").path
        )

        let r1 = resolver.resolve(requesterId: "claude-code:sess-t3-123", label: "some-label")
        XCTAssertEqual(r1.source, .t3Thread)
        XCTAssertEqual(r1.displayTitle, "검색 결과 정렬 버그")
        XCTAssertEqual(r1.threadId, "thr-1")

        let r2 = resolver.resolve(requesterId: "claude-code:sess-claude-456", label: "fallback-label")
        XCTAssertEqual(r2.source, .claudeSession)
        XCTAssertEqual(r2.displayTitle, "로그인 화면 레이아웃 수정")

        let r3 = resolver.resolve(requesterId: "claude-code:sess-label-only", label: "e2e checkout")
        XCTAssertEqual(r3.source, .label)
        XCTAssertEqual(r3.displayTitle, "e2e checkout")

        let r4 = resolver.resolve(requesterId: "codex:12345678-aaaa-bbbb", label: nil)
        XCTAssertEqual(r4.source, .requesterId)
        XCTAssertEqual(r4.displayTitle, "codex:12345678")
    }

    func testDurationAndMenuBarFormatting() {
        let now = Date(timeIntervalSince1970: 10_000)
        L10n.withLanguage("ko") {
            XCTAssertEqual(DurationFormatter.formatElapsed(from: now.addingTimeInterval(-42), to: now), "42초")
            XCTAssertEqual(DurationFormatter.formatElapsed(from: now.addingTimeInterval(-845), to: now), "14분")
            XCTAssertEqual(DurationFormatter.formatElapsed(from: now.addingTimeInterval(-5100), to: now), "1시간 25분")
            XCTAssertEqual(DurationFormatter.formatRemaining(until: now.addingTimeInterval(720), from: now), "12분")
            XCTAssertEqual(DurationFormatter.formatRemaining(until: now.addingTimeInterval(-5), from: now), "만료 임박")

            // Single machine formatting
            let singleNode = MachineNode(
                id: "m1", targetId: "local", name: "Sample MacBook Air", shortName: "Air",
                connection: .connected, drained: false, version: "0.12.0",
                capacity: CapacitySummary(running: 2, maxRunning: 2),
                load: nil, leases: [], queue: []
            )
            let singleSnap = MonitorSnapshot(
                targets: [TargetStatus(id: "local", name: "이 Mac", shortName: "Air", kind: .localAuto, result: .online(machines: [singleNode], gatewayQueue: [], daemonMode: "worker"))],
                updatedAt: now
            )
            XCTAssertEqual(MenuBarFormatter.format(snapshot: singleSnap), "2/2")

            // 4+ machines formatting aggregates cleanly
            let fourNodes = (1...4).map { i in
                MachineNode(
                    id: "m\(i)", targetId: "local", name: "Worker \(i)", shortName: "W\(i)",
                    connection: .connected, drained: false, version: "0.12.0",
                    capacity: CapacitySummary(running: 1, maxRunning: 2),
                    load: nil, leases: [], queue: []
                )
            }
            let fourSnap = MonitorSnapshot(
                targets: [TargetStatus(id: "local", name: "Fleet", shortName: "Fleet", kind: .localGateway, result: .online(machines: fourNodes, gatewayQueue: [], daemonMode: "gateway"))],
                updatedAt: now
            )
            XCTAssertEqual(MenuBarFormatter.format(snapshot: fourSnap), "4/8 (4대)")
        }
    }

    func testLeaseExpiryNoticeAppearsOnlyNearDeadline() {
        let now = Date(timeIntervalSince1970: 10_000)
        func notice(remaining: TimeInterval?) -> String? {
            LeaseInfo(
                id: "lse", deviceId: "dev", platform: "ios", deviceModel: "iPhone 17",
                osVersion: "27.0", mode: "slim", label: nil,
                session: ResolvedSession(displayTitle: "t", source: .t3Thread, requesterId: "claude-code:x"),
                grantedAt: now.addingTimeInterval(-600),
                ttlDeadline: remaining.map { now.addingTimeInterval($0) },
                lastUsedAt: nil
            ).expiryNotice(at: now)
        }

        L10n.withLanguage("ko") {
            XCTAssertNil(notice(remaining: nil))
            XCTAssertNil(notice(remaining: 14 * 60))
            XCTAssertEqual(notice(remaining: 3 * 60), "3분 후 만료")
            XCTAssertEqual(notice(remaining: 20), "20초 후 만료")
            XCTAssertEqual(notice(remaining: -1), "만료 임박")
        }
    }

    func testConfigStoreCreatesStarterAndSavesRoundTripWithSecurePermissions() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("simlockbar-cfg-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let configURL = tmpDir.appendingPathComponent("config.json")

        let first = ConfigStore.loadOrCreate(at: configURL)
        XCTAssertNil(first.warning)
        XCTAssertTrue(FileManager.default.fileExists(atPath: configURL.path))
        XCTAssertEqual(first.config.targets.count, 1)

        var updated = first.config
        updated.pollIntervalSeconds = 10
        updated.targets.append(
            TargetConfig(
                id: "mbp",
                name: "MacBook Pro",
                shortName: "Pro",
                kind: .http,
                enabled: true,
                url: "http://192.0.2.10:4700",
                token: "slk_test_token"
            )
        )
        try ConfigStore.save(updated, to: configURL)

        let attrs = try FileManager.default.attributesOfItem(atPath: configURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(perms, 0o600)

        let reloaded = ConfigStore.loadOrCreate(at: configURL)
        XCTAssertNil(reloaded.warning)
        XCTAssertEqual(reloaded.config.pollIntervalSeconds, 10)
        XCTAssertEqual(reloaded.config.targets.count, 2)
        XCTAssertEqual(reloaded.config.targets[1].shortName, "Pro")
        XCTAssertEqual(reloaded.config.targets[1].resolvedToken(), "slk_test_token")
    }

    func testSSHArgumentsEnableAcceptNewAndTerminateOptions() {
        let args = SimlockTargetFetcher.sshArguments(host: "junnos@100.80.227.8", remoteCommand: "simlock status --json")
        XCTAssertEqual(
            args,
            [
                "-o", "BatchMode=yes",
                "-o", "StrictHostKeyChecking=accept-new",
                "-o", "ConnectTimeout=4",
                "-o", "ServerAliveInterval=3",
                "--",
                "junnos@100.80.227.8",
                "simlock status --json",
            ]
        )
    }

    func testSSHErrorFormattingHandlesHostKeyMismatchAndStripsAcceptNewWarning() {
        L10n.withLanguage("ko") {
            let changedStderr = """
            @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
            @    WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!     @
            @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
            Offending ED25519 key in /Users/test/.ssh/known_hosts:12
            Host key verification failed.
            """
            XCTAssertEqual(
                SimlockTargetFetcher.formatSSHError(stderr: changedStderr, exitCode: 255),
                "원격 호스트 키가 변경되어 연결을 차단했습니다. 기기를 재설치했다면 ~/.ssh/known_hosts에서 기존 키를 제거하세요."
            )

            let acceptThenAuthFail = """
            Warning: Permanently added '100.80.227.8' (ED25519) to the list of known hosts.
            junnos@100.80.227.8: Permission denied (publickey).
            """
            XCTAssertEqual(
                SimlockTargetFetcher.formatSSHError(stderr: acceptThenAuthFail, exitCode: 255),
                "SSH 인증에 실패했습니다. 공개키 인증이나 SSH 에이전트 설정을 확인하세요."
            )

            let acceptThenCommandFail = """
            Warning: Permanently added '100.80.227.8' (ED25519) to the list of known hosts.
            zsh:1: command not found: simlock
            """
            XCTAssertEqual(
                SimlockTargetFetcher.formatSSHError(stderr: acceptThenCommandFail, exitCode: 127),
                "zsh:1: command not found: simlock"
            )

            XCTAssertEqual(
                SimlockTargetFetcher.formatSSHError(stderr: "   \n", exitCode: 255),
                "SSH 종료 코드 255"
            )
        }
    }

    func testGatewayWrappedRequesterIdsUnwrapAndFormatProxyFallback() throws {
        try L10n.withLanguage("ko") {
            let wrappedClaude = "gw:8296bead-7f19-4cf8-9a13-6dd9f1ab9ace:claude-code:830e36e4-9810-4e0b-9698-bac4dc6198ee"
            let parsedClaude = RequesterIdParser.parse(wrappedClaude)
            XCTAssertEqual(parsedClaude.agentKind, "claude-code")
            XCTAssertEqual(parsedClaude.sessionId, "830e36e4-9810-4e0b-9698-bac4dc6198ee")

            let wrappedProxy = "gw:8296bead-7f19-4cf8-9a13-6dd9f1ab9ace:8b086608609b36440d2d4cc4003d3592"
            let parsedProxy = RequesterIdParser.parse(wrappedProxy)
            XCTAssertNil(parsedProxy.agentKind)
            XCTAssertEqual(parsedProxy.sessionId, "8b086608609b36440d2d4cc4003d3592")

            let resolver = MapBackedTitleResolver(
                t3Titles: [
                    "830e36e4-9810-4e0b-9698-bac4dc6198ee": T3ThreadLookupResult(threadId: "thr-gw", title: "게이트웨이 경유 세션"),
                ]
            )

            let resolvedClaude = resolver.resolve(requesterId: wrappedClaude, label: nil, runId: nil)
            XCTAssertEqual(resolvedClaude.source, .t3Thread)
            XCTAssertEqual(resolvedClaude.displayTitle, "게이트웨이 경유 세션")

            let resolvedProxy = resolver.resolve(requesterId: wrappedProxy, label: nil, runId: "proxy-e55b526f64c82827")
            XCTAssertEqual(resolvedProxy.source, .requesterId)
            XCTAssertEqual(resolvedProxy.displayTitle, "프록시 리스 (8b086608)")

            let resolvedGenericGateway = resolver.resolve(requesterId: wrappedProxy, label: nil, runId: nil)
            XCTAssertEqual(resolvedGenericGateway.displayTitle, "게이트웨이 리스 (8b086608)")

            // Gateway normalization prefers top-level gateway lease metadata over worker `gw:...` wrappers.
            let gatewayJSON = """
            {
              "daemon": { "health": "running", "mode": "gateway", "version": "0.12.0" },
              "leases": [
                {
                  "id": "8b086608609b36440d2d4cc4003d3592",
                  "deviceId": "dev_1",
                  "requesterId": "8b086608609b36440d2d4cc4003d3592",
                  "grantedAt": 1797991360706,
                  "runId": "proxy-e55b526f64c82827"
                },
                {
                  "id": "lse_2",
                  "deviceId": "dev_2",
                  "requesterId": "claude-code:830e36e4-9810-4e0b-9698-bac4dc6198ee",
                  "grantedAt": 1797991400000,
                  "label": "gateway label"
                }
              ],
              "workers": [
                {
                  "id": "w1",
                  "label": "Junnos MacBook Air",
                  "connection": "connected",
                  "capacity": { "global": { "running": 2, "maxRunning": 2 } },
                  "devices": [
                    { "id": "dev_1", "spec": { "platform": "ios", "model": "iPhone 17 Pro", "osVersion": "27.0" }, "mode": "slim" },
                    { "id": "dev_2", "spec": { "platform": "ios", "model": "iPhone 17", "osVersion": "27.0" }, "mode": "slim" }
                  ],
                  "leases": [
                    {
                      "id": "8b086608609b36440d2d4cc4003d3592",
                      "deviceId": "dev_1",
                      "requesterId": "gw:8296bead-7f19-4cf8-9a13-6dd9f1ab9ace:8b086608609b36440d2d4cc4003d3592",
                      "grantedAt": 1797991360706
                    },
                    {
                      "id": "lse_2",
                      "deviceId": "dev_2",
                      "requesterId": "gw:8296bead-7f19-4cf8-9a13-6dd9f1ab9ace:lse_2",
                      "grantedAt": 1797991400000
                    }
                  ]
                }
              ]
            }
            """
            let payload = try JSONDecoder().decode(SimlockStatusPayload.self, from: Data(gatewayJSON.utf8))
            let result = StatusNormalizer.normalize(payload: payload, target: .defaultLocal, resolver: resolver)
            guard case .online(let machines, _, _) = result else {
                return XCTFail("Expected online result")
            }
            XCTAssertEqual(machines.count, 1)
            XCTAssertEqual(machines[0].leases.count, 2)
            XCTAssertEqual(machines[0].leases[0].session.displayTitle, "프록시 리스 (8b086608)")
            XCTAssertEqual(machines[0].leases[1].session.displayTitle, "게이트웨이 경유 세션")
            XCTAssertEqual(machines[0].leases[1].secondaryLabel, "gateway label")
        }
    }

    func testRemoteT3OutputParsingAndNegativeCacheLifecycle() {
        XCTAssertEqual(
            SimlockTargetFetcher.parseRemoteT3Output("\(SimlockTargetFetcher.remoteNoDatabaseSentinel)\n"),
            .databaseMissing
        )

        let tsv = "sess-1\tthr-1\t결제 화면 개선\nsess-1\tthr-old\t이전 제목\n"
        XCTAssertEqual(
            SimlockTargetFetcher.parseRemoteT3Output(tsv),
            .titles(["sess-1": T3ThreadLookupResult(threadId: "thr-1", title: "결제 화면 개선")])
        )

        let cache = RemoteT3DatabaseCache(negativeTTL: 600)
        let t0 = Date(timeIntervalSince1970: 10_000)
        XCTAssertFalse(cache.isMarkedMissing(host: "user@host", now: t0))

        cache.markMissing(host: "user@host", now: t0)
        XCTAssertTrue(cache.isMarkedMissing(host: "user@host", now: t0.addingTimeInterval(300)))
        XCTAssertFalse(cache.isMarkedMissing(host: "user@host", now: t0.addingTimeInterval(600)))

        cache.markMissing(host: "user@host", now: t0)
        cache.clear(host: "user@host")
        XCTAssertFalse(cache.isMarkedMissing(host: "user@host", now: t0.addingTimeInterval(10)))
    }

    func testAllSupportedLocalizationsShareCompleteKeysAndFormatSpecifiers() throws {
        var tables: [String: [String: String]] = [:]
        for lang in L10n.supportedLanguages {
            let bundle = try XCTUnwrap(L10n.bundle(forLanguage: lang), "Missing bundle for \(lang)")
            let url = try XCTUnwrap(
                bundle.url(forResource: "Localizable", withExtension: "strings"),
                "Missing Localizable.strings for \(lang)"
            )
            let data = try Data(contentsOf: url)
            let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
            let dict = try XCTUnwrap(plist as? [String: String], "Invalid strings dictionary for \(lang)")
            XCTAssertFalse(dict.isEmpty, "Empty strings table for \(lang)")
            tables[lang] = dict
        }

        let baseKeys = Set(try XCTUnwrap(tables["en"]).keys)
        let placeholderRegex = try NSRegularExpression(pattern: "%(?:([0-9]+)\\$)?(?:\\.[0-9]+)?(ll[du]|[@df])")

        func placeholderMap(in value: String) -> [Int: String] {
            let ns = value as NSString
            let matches = placeholderRegex.matches(in: value, range: NSRange(location: 0, length: ns.length))
            var result: [Int: String] = [:]
            var implicitIndex = 1
            for match in matches {
                let type = ns.substring(with: match.range(at: 2))
                if match.range(at: 1).location != NSNotFound,
                   let pos = Int(ns.substring(with: match.range(at: 1)))
                {
                    result[pos] = type
                } else {
                    result[implicitIndex] = type
                    implicitIndex += 1
                }
            }
            return result
        }

        let baseTable = try XCTUnwrap(tables["en"])
        for lang in L10n.supportedLanguages {
            let table = try XCTUnwrap(tables[lang])
            let keys = Set(table.keys)
            XCTAssertEqual(keys, baseKeys, "Key mismatch for \(lang): missing=\(baseKeys.subtracting(keys)), extra=\(keys.subtracting(baseKeys))")
            for key in baseKeys {
                let value = try XCTUnwrap(table[key])
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty value for \(lang):\(key)")
                XCTAssertEqual(
                    placeholderMap(in: value),
                    placeholderMap(in: try XCTUnwrap(baseTable[key])),
                    "Format specifier mismatch for \(lang):\(key)"
                )
            }
        }
    }

    func testCoreFormattingAcrossAllSupportedLanguages() {
        let now = Date(timeIntervalSince1970: 10_000)
        let lease = LeaseInfo(
            id: "lse", deviceId: "dev", platform: "ios", deviceModel: "iPhone 17",
            osVersion: "27.0", mode: "slim", label: nil,
            session: ResolvedSession(displayTitle: "t", source: .t3Thread, requesterId: "claude-code:x"),
            grantedAt: now.addingTimeInterval(-600),
            ttlDeadline: now.addingTimeInterval(3 * 60),
            lastUsedAt: nil
        )
        let queueItem = QueueInfo(
            id: "q1", position: 1, platform: "ios", requestedModel: "iPhone 17", osVersion: nil,
            session: ResolvedSession(displayTitle: "t", source: .label, requesterId: "x"),
            createdAt: now, stage: "queued", reasonCode: "memory-pressure", workerName: nil
        )
        let fourNodes = (1...4).map { i in
            MachineNode(
                id: "m\(i)", targetId: "local", name: "Worker \(i)", shortName: "W\(i)",
                connection: .connected, drained: false, version: "0.12.0",
                capacity: CapacitySummary(running: 1, maxRunning: 2),
                load: nil, leases: [], queue: []
            )
        }
        let fourSnap = MonitorSnapshot(
            targets: [TargetStatus(id: "local", name: "Fleet", shortName: "Fleet", kind: .localGateway, result: .online(machines: fourNodes, gatewayQueue: [], daemonMode: "gateway"))],
            updatedAt: now
        )
        let offlineSnap = MonitorSnapshot(
            targets: [TargetStatus(id: "local", name: "Host", shortName: "Host", kind: .http, result: .offline(message: "err"))],
            updatedAt: now
        )

        let expectations: [(lang: String, local: String, elapsed: String, expiry: String, reason: String, agg: String, offline: String, proxy: String, sshExit: String)] = [
            ("en", "This Mac", "1h 25m", "Expires in 3m", "Memory pressure", "4/8 (4 Macs)", "Offline", "Proxy lease (8b086608)", "SSH exited with code 255"),
            ("ko", "이 Mac", "1시간 25분", "3분 후 만료", "메모리 압박", "4/8 (4대)", "오프라인", "프록시 리스 (8b086608)", "SSH 종료 코드 255"),
            ("zh-Hans", "这台 Mac", "1小时25分钟", "3分钟后过期", "内存压力", "4/8 (4台)", "离线", "代理租约 (8b086608)", "SSH 退出码 255"),
            ("zh-Hant", "這台 Mac", "1小時25分鐘", "3分鐘後過期", "記憶體壓力", "4/8 (4台)", "離線", "代理租約 (8b086608)", "SSH 結束代碼 255"),
            ("ja", "この Mac", "1時間25分", "あと3分で期限切れ", "メモリ負荷", "4/8 (4台)", "オフライン", "プロキシリース (8b086608)", "SSH 終了コード 255"),
        ]

        for exp in expectations {
            L10n.withLanguage(exp.lang) {
                XCTAssertEqual(TargetConfig.defaultLocal.name, exp.local, exp.lang)
                XCTAssertEqual(DurationFormatter.formatElapsed(from: now.addingTimeInterval(-5100), to: now), exp.elapsed, exp.lang)
                XCTAssertEqual(lease.expiryNotice(at: now), exp.expiry, exp.lang)
                XCTAssertEqual(queueItem.localizedReason, exp.reason, exp.lang)
                XCTAssertEqual(MenuBarFormatter.format(snapshot: fourSnap), exp.agg, exp.lang)
                XCTAssertEqual(MenuBarFormatter.format(snapshot: offlineSnap), exp.offline, exp.lang)
                XCTAssertEqual(RequesterIdParser.compactDisplay("gw:123:8b086608609b", runId: "proxy-abc"), exp.proxy, exp.lang)
                XCTAssertEqual(SimlockTargetFetcher.formatSSHError(stderr: "", exitCode: 255), exp.sshExit, exp.lang)
            }
        }
    }

    func testSocketDaemonNotRunningErrorsAndLocalizedDescriptions() {
        XCTAssertTrue(SimlockSocketError.socketNotFound("/tmp/daemon.sock").isDaemonNotRunning)
        XCTAssertTrue(SimlockSocketError.connectFailed("/tmp/daemon.sock", ECONNREFUSED).isDaemonNotRunning)
        XCTAssertTrue(SimlockSocketError.connectFailed("/tmp/daemon.sock", ENOENT).isDaemonNotRunning)
        XCTAssertFalse(SimlockSocketError.connectFailed("/tmp/daemon.sock", EACCES).isDaemonNotRunning)
        XCTAssertFalse(SimlockSocketError.unexpectedEOF.isDaemonNotRunning)

        let expected: [(String, String)] = [
            ("en", "Simlock daemon is not running."),
            ("ko", "Simlock 데몬이 실행 중이지 않습니다."),
            ("ja", "Simlock デーモンが実行されていません。"),
            ("zh-Hans", "Simlock 守护进程未运行。"),
            ("zh-Hant", "Simlock 守護程式未執行。"),
        ]
        for (lang, text) in expected {
            L10n.withLanguage(lang) {
                XCTAssertEqual(SimlockSocketError.connectFailed("/tmp/daemon.sock", ECONNREFUSED).localizedDescription, text, lang)
                XCTAssertEqual(SimlockSocketError.connectFailed("/tmp/daemon.sock", ENOENT).localizedDescription, text, lang)
            }
        }

        L10n.withLanguage("ko") {
            XCTAssertTrue(
                SimlockSocketError.connectFailed("/tmp/daemon.sock", EACCES).localizedDescription.contains("errno \(EACCES)")
            )
        }
    }

    func testLocalDaemonRoleResolutionAndServiceDetection() throws {
        let tmpRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("simlockbar-daemon-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let simlockHome = tmpRoot.appendingPathComponent(".simlock", isDirectory: true)
        let gatewayDir = simlockHome.appendingPathComponent("gateway", isDirectory: true)
        let launchAgents = tmpRoot.appendingPathComponent("LaunchAgents", isDirectory: true)
        try FileManager.default.createDirectory(at: simlockHome, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: launchAgents, withIntermediateDirectories: true)

        XCTAssertEqual(LocalSimlockDaemonController.rolesToManage(for: .localWorker, simlockHome: simlockHome), [.worker])
        XCTAssertEqual(LocalSimlockDaemonController.rolesToManage(for: .localGateway, simlockHome: simlockHome), [.gateway])
        XCTAssertEqual(LocalSimlockDaemonController.rolesToManage(for: .http, simlockHome: simlockHome), [])
        XCTAssertEqual(LocalSimlockDaemonController.rolesToManage(for: .ssh, simlockHome: simlockHome), [])
        XCTAssertEqual(LocalSimlockDaemonController.rolesToManage(for: .socket, simlockHome: simlockHome), [])

        // Empty / worker-only `~/.simlock` -> worker only.
        XCTAssertEqual(LocalSimlockDaemonController.rolesToManage(for: .localAuto, simlockHome: simlockHome), [.worker])

        // Gateway-only `~/.simlock/gateway/config.json` -> gateway only.
        try FileManager.default.createDirectory(at: gatewayDir, withIntermediateDirectories: true)
        try "{}".write(to: gatewayDir.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        XCTAssertEqual(LocalSimlockDaemonController.rolesToManage(for: .localAuto, simlockHome: simlockHome), [.gateway])

        // Gateway + worker configs -> gateway first, then worker.
        try "{}".write(to: simlockHome.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        let roles = LocalSimlockDaemonController.rolesToManage(for: .localAuto, simlockHome: simlockHome)
        XCTAssertEqual(roles, [.gateway, .worker])

        let env = LocalDaemonEnvironmentStatus(cliPath: "/usr/local/bin/simlock", roles: roles, servicesInstalled: false)
        XCTAssertEqual(env.displayCommand(for: .start), "simlock --gateway daemon start && simlock daemon start")
        XCTAssertEqual(env.displayCommand(for: .install), "simlock --gateway daemon install && simlock daemon install")

        // Service installation detection requires all managed roles to have plists.
        XCTAssertFalse(LocalSimlockDaemonController.areServicesInstalled(roles: roles, launchAgentsDirectory: launchAgents))
        try "".write(
            to: launchAgents.appendingPathComponent("com.callstack.simlock.worker.plist"),
            atomically: true,
            encoding: .utf8
        )
        XCTAssertFalse(LocalSimlockDaemonController.areServicesInstalled(roles: roles, launchAgentsDirectory: launchAgents))
        try "".write(
            to: launchAgents.appendingPathComponent("com.callstack.simlock.gateway.plist"),
            atomically: true,
            encoding: .utf8
        )
        XCTAssertTrue(LocalSimlockDaemonController.areServicesInstalled(roles: roles, launchAgentsDirectory: launchAgents))
    }

    func testLocalDaemonControllerDiscoveryAndExecution() throws {
        let tmpRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("simlockbar-cli-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let binDir = tmpRoot.appendingPathComponent("bin", isDirectory: true)
        let simlockHome = tmpRoot.appendingPathComponent(".simlock", isDirectory: true)
        let gatewayDir = simlockHome.appendingPathComponent("gateway", isDirectory: true)
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: gatewayDir, withIntermediateDirectories: true)
        try "{}".write(to: simlockHome.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        try "{}".write(to: gatewayDir.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)

        let fakeCLI = binDir.appendingPathComponent("simlock")
        let logFile = tmpRoot.appendingPathComponent("invocations.log")

        // Non-executable file must be ignored by findCLI.
        try "#!/bin/sh\nexit 0\n".write(to: fakeCLI, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: fakeCLI.path)
        XCTAssertNil(LocalSimlockDaemonController.findCLI(in: [binDir.path]))

        // Executable fake CLI records every invocation.
        let script = """
        #!/bin/sh
        echo "$@" >> "\(logFile.path)"
        if [ "$FAIL_SIMLOCK" = "1" ]; then
          echo "Simulated daemon failure" >&2
          exit 2
        fi
        exit 0
        """
        try script.write(to: fakeCLI, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeCLI.path)
        XCTAssertEqual(LocalSimlockDaemonController.findCLI(in: [binDir.path]), fakeCLI.path)

        let controller = LocalSimlockDaemonController(homeDirectory: tmpRoot, timeoutSeconds: 10)
        try controller.run(
            action: .install,
            for: .localAuto,
            simlockHome: simlockHome,
            cliPathOverride: fakeCLI.path,
            baseEnvironment: ["PATH": "/usr/bin:/bin"]
        )

        let recorded = try String(contentsOf: logFile, encoding: .utf8)
            .split(whereSeparator: \.isNewline)
            .map(String.init)
        XCTAssertEqual(recorded, [
            "--gateway daemon install",
            "daemon install",
        ])

        XCTAssertThrowsError(
            try controller.run(
                action: .start,
                for: .localWorker,
                simlockHome: simlockHome,
                cliPathOverride: fakeCLI.path,
                baseEnvironment: ["PATH": "/usr/bin:/bin", "FAIL_SIMLOCK": "1"]
            )
        ) { error in
            XCTAssertEqual(error as? LocalDaemonControlError, .commandFailed("Simulated daemon failure"))
        }
    }
}
