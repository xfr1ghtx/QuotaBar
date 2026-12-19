import Foundation

public enum Provider: String, Sendable, Hashable {
    case claude
    case codex

    public var displayName: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        }
    }
}

/// One CLI login: a provider plus the config directory that holds its state.
public struct Account: Identifiable, Sendable, Hashable {
    public let provider: Provider
    public let configDir: URL
    /// `true` for `~/.claude` / `~/.codex`, which the CLIs use without an environment override.
    public let isDefault: Bool

    public init(provider: Provider, configDir: URL, isDefault: Bool) {
        self.provider = provider
        self.configDir = configDir.standardizedFileURL
        self.isDefault = isDefault
    }

    public var id: String { "\(provider.rawValue):\(configDir.path)" }

    /// `~/.claude-second`-style path for display.
    public var displayPath: String {
        "~/" + configDir.lastPathComponent
    }

    /// Command that makes the CLI use this account, e.g. `CODEX_HOME=~/.codex-second codex`.
    public var cliCommand: String {
        switch provider {
        case .claude: isDefault ? "claude" : "CLAUDE_CONFIG_DIR=\(displayPath) claude"
        case .codex: isDefault ? "codex" : "CODEX_HOME=\(displayPath) codex"
        }
    }
}

public struct QuotaWindow: Identifiable, Sendable, Hashable {
    public let id: String
    public let title: String
    public let usedPercent: Double
    public let resetsAt: Date?

    public init(id: String, title: String, usedPercent: Double, resetsAt: Date?) {
        self.id = id
        self.title = title
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
    }

    public var remainingPercent: Double {
        min(100, max(0, 100 - usedPercent))
    }

    /// Recorded values stay valid until the window resets; after that the limit is full again.
    public func current(at now: Date) -> QuotaWindow {
        guard let resetsAt, resetsAt <= now, usedPercent != 0 else { return self }
        return QuotaWindow(id: id, title: title, usedPercent: 0, resetsAt: resetsAt)
    }
}

public enum QuotaError: Error, Sendable, Equatable {
    /// No stored login for this account.
    case notLoggedIn
    /// Claude: no statusline payload file, so Claude Code does not save limits for this account.
    case statuslineNotConfigured
    /// The CLI has not reported limits yet (no request made since setup or in the current session).
    case noUsageData
    case invalidData(String)
}

/// Next subscription charge, estimated as monthly.
public struct BillingDate: Sendable, Equatable {
    public enum Basis: Sendable, Equatable {
        /// From the date the subscription was created (Claude metadata).
        case subscriptionStart(Date)
        /// From the last payment date entered by the user.
        case lastPayment(Date)
    }

    public let date: Date
    public let basis: Basis

    public init(date: Date, basis: Basis) {
        self.date = date
        self.basis = basis
    }
}

/// What one account's local files say right now.
public struct AccountSnapshot: Sendable {
    public var plan: String?
    public var email: String?
    public var result: Result<[QuotaWindow], QuotaError>
    /// When the CLI recorded the limits in `result`.
    public var recordedAt: Date?
    /// Claude only: when the current subscription was created.
    public var subscriptionStart: Date?

    public init(
        plan: String? = nil,
        email: String? = nil,
        result: Result<[QuotaWindow], QuotaError>,
        recordedAt: Date? = nil,
        subscriptionStart: Date? = nil
    ) {
        self.plan = plan
        self.email = email
        self.result = result
        self.recordedAt = recordedAt
        self.subscriptionStart = subscriptionStart
    }
}
