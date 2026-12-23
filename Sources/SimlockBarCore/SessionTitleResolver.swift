import Foundation
import SQLite3

public protocol SessionTitleResolving: Sendable {
    func resolve(requesterId: String, label: String?, runId: String?) -> ResolvedSession
}

public extension SessionTitleResolving {
    func resolve(requesterId: String, label: String?) -> ResolvedSession {
        resolve(requesterId: requesterId, label: label, runId: nil)
    }
}

public enum RequesterIdParser {
    /// Unwraps Simlock gateway-proxied requester IDs (`"gw:<gateway-id>:<inner-requester-id>"`).
    public static func unwrapGatewayPrefix(_ requesterId: String) -> (gatewayId: String?, innerRequesterId: String) {
        guard requesterId.hasPrefix("gw:") else {
            return (nil, requesterId)
        }
        let afterPrefix = requesterId.dropFirst(3)
        guard let nextColon = afterPrefix.firstIndex(of: ":") else {
            return (nil, requesterId)
        }
        let gatewayId = String(afterPrefix[..<nextColon])
        let inner = String(afterPrefix[afterPrefix.index(after: nextColon)...])
        guard !gatewayId.isEmpty, !inner.isEmpty else {
            return (nil, requesterId)
        }
        return (gatewayId, inner)
    }

    /// Extracts `(agentKind, sessionUUID)` from strings like `"claude-code:00000000-..."`,
    /// `"codex:..."`, or gateway-wrapped `"gw:<gateway-id>:claude-code:00000000-..."`.
    public static func parse(_ requesterId: String) -> (agentKind: String?, sessionId: String) {
        let (_, inner) = unwrapGatewayPrefix(requesterId)
        if let colonIndex = inner.firstIndex(of: ":") {
            let kind = String(inner[..<colonIndex])
            let rest = String(inner[inner.index(after: colonIndex)...])
            return (kind.isEmpty ? nil : kind, rest)
        }
        return (nil, inner)
    }

    public static func compactDisplay(_ requesterId: String, runId: String? = nil) -> String {
        let (gatewayId, inner) = unwrapGatewayPrefix(requesterId)
        let parsed = parse(inner)
        let shortId = parsed.sessionId.count > 8 ? String(parsed.sessionId.prefix(8)) : parsed.sessionId
        if let runId, runId.hasPrefix("proxy-") {
            return L10n.format("lease.proxy_fallback", shortId)
        }
        if let kind = parsed.agentKind {
            return "\(kind):\(shortId)"
        }
        if gatewayId != nil {
            return L10n.format("lease.gateway_fallback", shortId)
        }
        return shortId
    }
}

public struct T3ThreadLookupResult: Equatable, Sendable {
    public let threadId: String
    public let title: String

    public init(threadId: String, title: String) {
        self.threadId = threadId
        self.title = title
    }
}

/// Strictly read-only SQLite lookup against T3 Code's `statev2.sqlite`.
/// Uses the indexed `json_extract(payload_json, '$.nativeThreadRef.nativeId')` expression.
public final class T3SQLiteTitleLookup: @unchecked Sendable {
    private let databasePath: String

    public init(databasePath: String) {
        self.databasePath = PathExpander.expand(databasePath)
    }

    public func lookup(nativeSessionIds: [String]) -> [String: T3ThreadLookupResult] {
        let uniqueIds = Array(Set(nativeSessionIds.filter { !$0.isEmpty }))
        guard !uniqueIds.isEmpty, FileManager.default.fileExists(atPath: databasePath) else {
            return [:]
        }

        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(databasePath, &db, flags, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return [:]
        }
        defer { sqlite3_close(db) }

        sqlite3_busy_timeout(db, 300)

        let placeholders = Array(repeating: "?", count: uniqueIds.count).joined(separator: ", ")
        let sql = """
        SELECT
            json_extract(pt.payload_json, '$.nativeThreadRef.nativeId') AS native_id,
            t.thread_id,
            t.title
        FROM orchestration_v2_projection_provider_threads pt
        JOIN orchestration_v2_projection_threads t ON t.thread_id = pt.thread_id
        WHERE json_extract(pt.payload_json, '$.nativeThreadRef.nativeId') IN (\(placeholders))
        ORDER BY pt.updated_at DESC
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return [:]
        }
        defer { sqlite3_finalize(stmt) }

        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (idx, sessionId) in uniqueIds.enumerated() {
            sqlite3_bind_text(stmt, Int32(idx + 1), sessionId, -1, transient)
        }

        var results: [String: T3ThreadLookupResult] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard
                let nativePtr = sqlite3_column_text(stmt, 0),
                let threadPtr = sqlite3_column_text(stmt, 1),
                let titlePtr = sqlite3_column_text(stmt, 2)
            else { continue }

            let nativeId = String(cString: nativePtr)
            let threadId = String(cString: threadPtr)
            let title = String(cString: titlePtr).trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty, results[nativeId] == nil {
                results[nativeId] = T3ThreadLookupResult(threadId: threadId, title: title)
            }
        }
        return results
    }
}

/// Fallback reader for standalone Claude Code CLI sessions (`~/.claude/projects/*/<uuid>.jsonl`).
public final class ClaudeTranscriptTitleLookup: @unchecked Sendable {
    private let projectsDirectory: String

    public init(projectsDirectory: String) {
        self.projectsDirectory = PathExpander.expand(projectsDirectory)
    }

    public func lookup(sessionId: String) -> String? {
        guard !sessionId.isEmpty, FileManager.default.fileExists(atPath: projectsDirectory) else {
            return nil
        }

        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(atPath: projectsDirectory) else {
            return nil
        }

        let filename = "\(sessionId).jsonl"
        for dir in dirs {
            let candidate = (projectsDirectory as NSString)
                .appendingPathComponent(dir)
                .appending("/\(filename)")
            if fm.fileExists(atPath: candidate) {
                return extractTitle(fromJSONLAt: candidate)
            }
        }
        return nil
    }

    private func extractTitle(fromJSONLAt path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }

        // Read up to first 64 KiB to keep polling lightweight.
        let data = (try? handle.read(upToCount: 65_536)) ?? Data()
        guard let text = String(data: data, encoding: .utf8) else { return nil }

        var fallbackUserMessage: String?
        for line in text.split(separator: "\n") {
            guard let lineData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any]
            else { continue }

            if let type = obj["type"] as? String {
                if type == "custom-title", let custom = obj["customTitle"] as? String, !custom.isEmpty {
                    return custom.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if type == "summary", let summary = obj["summary"] as? String, !summary.isEmpty {
                    return summary.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if type == "user", fallbackUserMessage == nil {
                    if let message = obj["message"] as? [String: Any],
                       let content = message["content"] as? String {
                        let cleaned = content
                            .replacingOccurrences(of: "\n", with: " ")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !cleaned.isEmpty {
                            fallbackUserMessage = String(cleaned.prefix(60))
                        }
                    }
                }
            }
        }
        return fallbackUserMessage
    }
}

/// Snapshot-scoped resolver backed by pre-fetched T3/Claude title maps so normalization stays pure and fast.
public struct MapBackedTitleResolver: SessionTitleResolving {
    private let t3Titles: [String: T3ThreadLookupResult]
    private let claudeTitles: [String: String]

    public init(
        t3Titles: [String: T3ThreadLookupResult] = [:],
        claudeTitles: [String: String] = [:]
    ) {
        self.t3Titles = t3Titles
        self.claudeTitles = claudeTitles
    }

    public func resolve(requesterId: String, label: String?, runId: String? = nil) -> ResolvedSession {
        let (_, inner) = RequesterIdParser.unwrapGatewayPrefix(requesterId)
        let parsed = RequesterIdParser.parse(inner)

        if let t3 = t3Titles[parsed.sessionId] ?? t3Titles[inner] ?? t3Titles[requesterId] {
            return ResolvedSession(
                displayTitle: t3.title,
                source: .t3Thread,
                requesterId: requesterId,
                threadId: t3.threadId,
                agentKind: parsed.agentKind
            )
        }

        if let claudeTitle = claudeTitles[parsed.sessionId] {
            return ResolvedSession(
                displayTitle: claudeTitle,
                source: .claudeSession,
                requesterId: requesterId,
                threadId: nil,
                agentKind: parsed.agentKind
            )
        }

        if let label, !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return ResolvedSession(
                displayTitle: label.trimmingCharacters(in: .whitespacesAndNewlines),
                source: .label,
                requesterId: requesterId,
                threadId: nil,
                agentKind: parsed.agentKind
            )
        }

        return ResolvedSession(
            displayTitle: RequesterIdParser.compactDisplay(requesterId, runId: runId),
            source: .requesterId,
            requesterId: requesterId,
            threadId: nil,
            agentKind: parsed.agentKind
        )
    }

    public static func build(
        forRequesterIds requesterIds: [String],
        t3DatabasePath: String?,
        claudeProjectsPath: String?,
        extraT3Titles: [String: T3ThreadLookupResult] = [:]
    ) -> MapBackedTitleResolver {
        let sessionIds = Array(Set(requesterIds.map { RequesterIdParser.parse($0).sessionId }))

        var t3Map = extraT3Titles
        if let t3DatabasePath, !sessionIds.isEmpty {
            let localT3 = T3SQLiteTitleLookup(databasePath: t3DatabasePath)
                .lookup(nativeSessionIds: sessionIds)
            for (k, v) in localT3 where t3Map[k] == nil {
                t3Map[k] = v
            }
        }

        var claudeMap: [String: String] = [:]
        if let claudeProjectsPath {
            let missingIds = sessionIds.filter { t3Map[$0] == nil }
            if !missingIds.isEmpty {
                let claudeLookup = ClaudeTranscriptTitleLookup(projectsDirectory: claudeProjectsPath)
                for sid in missingIds {
                    if let title = claudeLookup.lookup(sessionId: sid) {
                        claudeMap[sid] = title
                    }
                }
            }
        }

        return MapBackedTitleResolver(t3Titles: t3Map, claudeTitles: claudeMap)
    }
}
