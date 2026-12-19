import Foundation

/// Identity of the ChatGPT login stored in `<CODEX_HOME>/auth.json`. Only the identity token's
/// claims are read (email, plan); access tokens are never used.
public enum CodexAccountInfo {
    public struct Info: Sendable, Equatable {
        public let email: String?
        public let planType: String?
    }

    public static func parse(authFile data: Data) throws -> Info {
        struct Stored: Decodable {
            struct Tokens: Decodable {
                let idToken: String?
            }
            let tokens: Tokens?
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let stored: Stored
        do {
            stored = try decoder.decode(Stored.self, from: data)
        } catch {
            throw QuotaError.invalidData("неизвестный формат auth.json")
        }
        // API-key logins have no ChatGPT tokens and therefore no subscription limits.
        guard let tokens = stored.tokens else { throw QuotaError.notLoggedIn }

        let claims = tokens.idToken.flatMap(JWT.claims)
        let auth = claims?["https://api.openai.com/auth"] as? [String: Any]
        return Info(email: claims?["email"] as? String, planType: auth?["chatgpt_plan_type"] as? String)
    }
}

/// Reads the rate limits Codex CLI records in its session logs
/// (`<CODEX_HOME>/sessions/**/rollout-*.jsonl`, `token_count` events).
public enum CodexRollout {
    public struct Usage: Sendable, Equatable {
        public let windows: [QuotaWindow]
        public let planType: String?
        public let recordedAt: Date?
    }

    /// Latest recorded limits across the most recently modified session logs.
    public static func latestUsage(codexHome: URL, fileManager: FileManager = .default) -> Usage? {
        var files: [(url: URL, modified: Date)] = []
        for root in ["sessions", "archived_sessions"] {
            guard let enumerator = fileManager.enumerator(
                at: codexHome.appendingPathComponent(root),
                includingPropertiesForKeys: [.contentModificationDateKey]
            ) else { continue }
            for case let url as URL in enumerator
            where url.lastPathComponent.hasPrefix("rollout-") && url.pathExtension == "jsonl" {
                let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                files.append((url, modified ?? .distantPast))
            }
        }
        // A fresh session may not have a token_count event yet, so fall back to earlier logs.
        for file in files.sorted(by: { $0.modified > $1.modified }).prefix(10) {
            if let usage = latestUsage(inFile: file.url) { return usage }
        }
        return nil
    }

    /// Logs can be many megabytes; limits are logged after every response, so the tail is enough.
    static func latestUsage(inFile url: URL, tailBytes: UInt64 = 2 << 20) -> Usage? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        let offset = size > tailBytes ? size - tailBytes : 0
        guard (try? handle.seek(toOffset: offset)) != nil, let data = try? handle.readToEnd() else { return nil }
        return latestUsage(inTail: data, startsAtLineBoundary: offset == 0)
    }

    static func latestUsage(inTail data: Data, startsAtLineBoundary: Bool) -> Usage? {
        var lines = data.split(separator: UInt8(ascii: "\n"))
        if !startsAtLineBoundary, !lines.isEmpty {
            lines.removeFirst() // cut in the middle
        }
        let marker = Data(#""rate_limits""#.utf8)
        for line in lines.reversed() where line.range(of: marker) != nil {
            if let usage = parse(line: Data(line)) { return usage }
        }
        return nil
    }

    static func parse(line: Data) -> Usage? {
        struct Window: Decodable {
            let usedPercent: Double
            let windowMinutes: Double?
            let resetsAt: Double?
            let resetsInSeconds: Double?
        }
        struct RateLimits: Decodable {
            let limitId: String?
            let primary: Window?
            let secondary: Window?
            let planType: String?
        }
        struct Payload: Decodable {
            let type: String?
            let rateLimits: RateLimits?
        }
        struct Line: Decodable {
            let timestamp: String?
            let payload: Payload?
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let line = try? decoder.decode(Line.self, from: line),
              line.payload?.type == "token_count",
              let limits = line.payload?.rateLimits,
              limits.limitId == nil || limits.limitId == "codex"
        else { return nil }

        let recordedAt = line.timestamp.flatMap(ISODate.parse)
        let windows = [("primary", limits.primary), ("secondary", limits.secondary)].compactMap { id, window -> QuotaWindow? in
            guard let window else { return nil }
            // Older Codex versions logged a relative reset time instead of an absolute one.
            let resetsAt = window.resetsAt.map { Date(timeIntervalSince1970: $0) }
                ?? window.resetsInSeconds.flatMap { seconds in recordedAt.map { $0.addingTimeInterval(seconds) } }
            return QuotaWindow(
                id: id,
                title: windowTitle(seconds: window.windowMinutes.map { $0 * 60 }),
                usedPercent: window.usedPercent,
                resetsAt: resetsAt
            )
        }
        guard !windows.isEmpty else { return nil }
        return Usage(windows: windows, planType: limits.planType, recordedAt: recordedAt)
    }

    static func windowTitle(seconds: Double?) -> String {
        guard let seconds, seconds > 0 else { return "Лимит" }
        let hours = Int((seconds / 3600).rounded())
        switch hours {
        case 168: return "Неделя"
        case 24: return "День"
        case ..<24: return "Сессия (\(max(hours, 1)) ч)"
        default: return "\(Int((Double(hours) / 24).rounded())) дн."
        }
    }
}

public enum PlanName {
    /// `pro` → `Pro`, `plus` → `Plus`.
    public static func capitalized(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        return raw.prefix(1).uppercased() + raw.dropFirst()
    }
}

enum JWT {
    /// Decodes the payload without verifying the signature: used only to read display data.
    static func claims(_ token: String) -> [String: Any]? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var base64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
