import Foundation

public enum ClaudeAccountInfo {
    public struct Metadata: Sendable, Equatable {
        public let email: String?
        public let subscriptionStart: Date?
    }

    /// Account metadata file: `~/.claude.json` for the default dir, `<dir>/.claude.json` otherwise.
    public static func metadataFile(for account: Account, home: URL) -> URL {
        account.isDefault
            ? home.appendingPathComponent(".claude.json")
            : account.configDir.appendingPathComponent(".claude.json")
    }

    /// `nil` when there is no signed-in Claude account in the file.
    public static func metadata(from data: Data) -> Metadata? {
        struct Stored: Decodable {
            struct OAuthAccount: Decodable {
                let emailAddress: String?
                let subscriptionCreatedAt: String?
            }
            let oauthAccount: OAuthAccount?
        }
        guard let account = (try? JSONDecoder().decode(Stored.self, from: data))?.oauthAccount else { return nil }
        return Metadata(
            email: account.emailAddress,
            subscriptionStart: account.subscriptionCreatedAt.flatMap(ISODate.parse)
        )
    }
}

/// Reads the payload Claude Code passes to the status line command, saved by the user's statusline script
/// to `<config dir>/statusline-last.json`. Claude Code includes `rate_limits` for Pro/Max subscribers
/// after the first API response of a session (https://code.claude.com/docs/en/statusline).
public enum ClaudeStatusline {
    public static let fileName = "statusline-last.json"

    /// Throws `.noUsageData` when the payload has no limits yet.
    public static func parse(_ data: Data) throws -> [QuotaWindow] {
        struct Window: Decodable {
            let usedPercentage: Double?
            let resetsAt: Double?
        }
        struct RateLimits: Decodable {
            let fiveHour: Window?
            let sevenDay: Window?
        }
        struct Payload: Decodable {
            let rateLimits: RateLimits?
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let payload: Payload
        do {
            payload = try decoder.decode(Payload.self, from: data)
        } catch {
            throw QuotaError.invalidData("не удалось разобрать \(fileName)")
        }

        let candidates: [(String, String, Window?)] = [
            ("five_hour", "Сессия (5 ч)", payload.rateLimits?.fiveHour),
            ("seven_day", "Неделя", payload.rateLimits?.sevenDay),
        ]
        let windows = candidates.compactMap { id, title, window -> QuotaWindow? in
            guard let window, let used = window.usedPercentage else { return nil }
            return QuotaWindow(
                id: id,
                title: title,
                usedPercent: used,
                resetsAt: window.resetsAt.map { Date(timeIntervalSince1970: $0) }
            )
        }
        guard !windows.isEmpty else { throw QuotaError.noUsageData }
        return windows
    }
}

enum ISODate {
    /// Accepts RFC 3339 timestamps with or without fractional seconds of any precision.
    static func parse(_ string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        var trimmed = string
        if let fraction = trimmed.range(of: #"\.\d+"#, options: .regularExpression) {
            trimmed.removeSubrange(fraction)
        }
        return formatter.date(from: trimmed)
    }
}
