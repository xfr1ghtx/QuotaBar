import Foundation

/// Reads the limits that the CLIs themselves saved on disk. Makes no network requests and does not
/// touch credentials, so values are as fresh as the last CLI activity on this Mac.
public struct QuotaReader: Sendable {
    private let home: URL

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
    }

    public func read(_ account: Account, now: Date = Date()) -> AccountSnapshot {
        switch account.provider {
        case .claude: readClaude(account, now: now)
        case .codex: readCodex(account, now: now)
        }
    }

    private func readClaude(_ account: Account, now: Date) -> AccountSnapshot {
        guard let data = try? Data(contentsOf: ClaudeAccountInfo.metadataFile(for: account, home: home)),
              let metadata = ClaudeAccountInfo.metadata(from: data)
        else {
            return AccountSnapshot(result: .failure(.notLoggedIn))
        }
        var snapshot = AccountSnapshot(
            email: metadata.email,
            result: .failure(.statuslineNotConfigured),
            subscriptionStart: metadata.subscriptionStart
        )

        let file = account.configDir.appendingPathComponent(ClaudeStatusline.fileName)
        guard let payload = try? Data(contentsOf: file) else { return snapshot }
        do {
            snapshot.result = .success(try ClaudeStatusline.parse(payload).map { $0.current(at: now) })
            snapshot.recordedAt = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        } catch {
            snapshot.result = .failure(error as? QuotaError ?? .invalidData(error.localizedDescription))
        }
        return snapshot
    }

    private func readCodex(_ account: Account, now: Date) -> AccountSnapshot {
        guard let data = try? Data(contentsOf: account.configDir.appendingPathComponent("auth.json")) else {
            return AccountSnapshot(result: .failure(.notLoggedIn))
        }
        let info: CodexAccountInfo.Info
        do {
            info = try CodexAccountInfo.parse(authFile: data)
        } catch {
            return AccountSnapshot(result: .failure(error as? QuotaError ?? .invalidData(error.localizedDescription)))
        }

        var snapshot = AccountSnapshot(
            plan: PlanName.capitalized(info.planType),
            email: info.email,
            result: .failure(.noUsageData)
        )
        guard let usage = CodexRollout.latestUsage(codexHome: account.configDir) else { return snapshot }
        snapshot.plan = PlanName.capitalized(usage.planType) ?? snapshot.plan
        snapshot.result = .success(usage.windows.map { $0.current(at: now) })
        snapshot.recordedAt = usage.recordedAt
        return snapshot
    }
}
