import Foundation
import Testing
@testable import QuotaCore

@Suite struct ClaudeTests {
    @Test func parsesStatuslineRateLimits() throws {
        let json = """
        {"model": {"display_name": "Opus"},
         "rate_limits": {"five_hour": {"used_percentage": 23.5, "resets_at": 1797615000},
                         "seven_day": {"used_percentage": 41.2, "resets_at": 1797645600}}}
        """
        let windows = try ClaudeStatusline.parse(Data(json.utf8))

        #expect(windows.map(\.id) == ["five_hour", "seven_day"])
        #expect(windows.map(\.title) == ["Сессия (5 ч)", "Неделя"])
        #expect(windows[0].usedPercent == 23.5)
        #expect(windows[0].resetsAt == Date(timeIntervalSince1970: 1_797_615_000))
    }

    @Test func statuslineWindowsMayBeIndividuallyAbsent() throws {
        let json = #"{"rate_limits": {"seven_day": {"used_percentage": 52, "resets_at": 1797645600}}}"#
        #expect(try ClaudeStatusline.parse(Data(json.utf8)).map(\.id) == ["seven_day"])
    }

    @Test func statuslineWithoutLimitsMeansNoDataYet() {
        // Claude Code adds rate_limits only after the first API response of a session.
        #expect(throws: QuotaError.noUsageData) {
            try ClaudeStatusline.parse(Data(#"{"model": {"display_name": "Opus"}}"#.utf8))
        }
    }

    @Test func malformedStatuslineIsInvalidData() {
        #expect(throws: QuotaError.invalidData("не удалось разобрать statusline-last.json")) {
            try ClaudeStatusline.parse(Data("{\"rate_limits\": ".utf8))
        }
    }

    @Test func readsEmailAndSubscriptionStartFromMetadata() {
        let data = Data(#"""
        {"oauthAccount": {"emailAddress": "a@b.c", "subscriptionCreatedAt": "2026-11-05T20:22:21.075449Z"}, "projects": {}}
        """#.utf8)
        let metadata = ClaudeAccountInfo.metadata(from: data)

        #expect(metadata?.email == "a@b.c")
        #expect(metadata?.subscriptionStart == Date(timeIntervalSince1970: 1_793_910_141))
    }

    @Test func metadataWithoutOAuthAccountIsNil() {
        #expect(ClaudeAccountInfo.metadata(from: Data(#"{"projects": {}}"#.utf8)) == nil)
    }

    @Test func metadataFileLocationDependsOnDefaultDir() {
        let home = URL(fileURLWithPath: "/Users/test")
        let defaultAccount = Account(provider: .claude, configDir: home.appendingPathComponent(".claude"), isDefault: true)
        let second = Account(provider: .claude, configDir: home.appendingPathComponent(".claude-second"), isDefault: false)

        #expect(ClaudeAccountInfo.metadataFile(for: defaultAccount, home: home).path == "/Users/test/.claude.json")
        #expect(ClaudeAccountInfo.metadataFile(for: second, home: home).path == "/Users/test/.claude-second/.claude.json")
    }
}

@Suite struct CodexTests {
    static let tokenCountLine = """
    {"timestamp":"2026-12-18T14:00:12.923Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{}},\
    "rate_limits":{"limit_id":"codex","primary":{"used_percent":96.0,"window_minutes":10080,"resets_at":1797683046},\
    "secondary":null,"plan_type":"pro"}}}
    """

    @Test func parsesTokenCountEvent() throws {
        let usage = try #require(CodexRollout.parse(line: Data(Self.tokenCountLine.utf8)))

        #expect(usage.planType == "pro")
        #expect(usage.recordedAt == Date(timeIntervalSince1970: 1_797_602_412))
        #expect(usage.windows == [
            QuotaWindow(id: "primary", title: "Неделя", usedPercent: 96, resetsAt: Date(timeIntervalSince1970: 1_797_683_046)),
        ])
    }

    @Test func supportsRelativeResetFromOlderVersions() throws {
        let line = """
        {"timestamp":"2026-12-18T14:00:00Z","payload":{"type":"token_count","rate_limits":{\
        "primary":{"used_percent":10,"window_minutes":300,"resets_in_seconds":60},\
        "secondary":{"used_percent":20,"window_minutes":10080,"resets_in_seconds":3600}}}}
        """
        let usage = try #require(CodexRollout.parse(line: Data(line.utf8)))
        let recordedAt = Date(timeIntervalSince1970: 1_797_602_400)

        #expect(usage.windows.map(\.title) == ["Сессия (5 ч)", "Неделя"])
        #expect(usage.windows.map(\.resetsAt) == [recordedAt.addingTimeInterval(60), recordedAt.addingTimeInterval(3600)])
    }

    @Test func ignoresOtherEventsAndLimits() {
        let message = #"{"timestamp":"2026-12-18T14:00:00Z","payload":{"type":"agent_message","message":"rate_limits"}}"#
        let otherLimit = Self.tokenCountLine.replacingOccurrences(of: #""limit_id":"codex""#, with: #""limit_id":"other""#)
        let noLimits = #"{"timestamp":"2026-12-18T14:00:00Z","payload":{"type":"token_count","rate_limits":null}}"#

        #expect(CodexRollout.parse(line: Data(message.utf8)) == nil)
        #expect(CodexRollout.parse(line: Data(otherLimit.utf8)) == nil)
        #expect(CodexRollout.parse(line: Data(noLimits.utf8)) == nil)
    }

    @Test func takesLastCompleteEventFromTail() throws {
        let older = Self.tokenCountLine.replacingOccurrences(of: "96.0", with: "50.0")
        let tail = """
        cut-in-the-middle "rate_limits" garbage
        \(older)
        {"timestamp":"2026-12-18T14:00:13Z","payload":{"type":"agent_message"}}
        \(Self.tokenCountLine)
        {"timestamp":"2026-12-18T14:00:14Z","payload":{"type":"token_count","rate_limits":{"primary":{"used_pe
        """
        let usage = try #require(CodexRollout.latestUsage(inTail: Data(tail.utf8), startsAtLineBoundary: false))
        #expect(usage.windows.first?.usedPercent == 96)
    }

    @Test func fallsBackToEarlierSessionWhenNewestHasNoLimits() throws {
        let home = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: home) }
        let day = home.appendingPathComponent("sessions/2026/12/18")
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        let old = day.appendingPathComponent("rollout-old.jsonl")
        let new = day.appendingPathComponent("rollout-new.jsonl")
        try Data((Self.tokenCountLine + "\n").utf8).write(to: old)
        try Data(#"{"payload":{"type":"session_meta"}}"#.utf8).write(to: new)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: old.path)

        let usage = CodexRollout.latestUsage(codexHome: home)
        #expect(usage?.windows.first?.usedPercent == 96)
    }

    @Test func readsIdentityFromAuthFile() throws {
        let id = makeJWT(["email": "u@x.y", "https://api.openai.com/auth": ["chatgpt_plan_type": "plus"]])
        let json = #"{"auth_mode": "chatgpt", "tokens": {"access_token": "a", "id_token": "\#(id)", "refresh_token": "r"}}"#

        let info = try CodexAccountInfo.parse(authFile: Data(json.utf8))
        #expect(info == CodexAccountInfo.Info(email: "u@x.y", planType: "plus"))
    }

    @Test func apiKeyLoginHasNoSubscription() {
        #expect(throws: QuotaError.notLoggedIn) {
            try CodexAccountInfo.parse(authFile: Data(#"{"auth_mode": "apikey", "OPENAI_API_KEY": "sk-test", "tokens": null}"#.utf8))
        }
    }

    @Test func windowTitles() {
        #expect(CodexRollout.windowTitle(seconds: 18_000) == "Сессия (5 ч)")
        #expect(CodexRollout.windowTitle(seconds: 604_800) == "Неделя")
        #expect(CodexRollout.windowTitle(seconds: 86_400) == "День")
        #expect(CodexRollout.windowTitle(seconds: nil) == "Лимит")
    }
}

@Suite struct QuotaReaderTests {
    @Test func readsClaudeStatuslineWithItsModificationTime() throws {
        let home = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: home) }
        let account = try makeClaudeAccount(in: home, ".claude-second", metadata: #"{"oauthAccount": {"emailAddress": "a@b.c"}}"#)
        let statusline = account.configDir.appendingPathComponent("statusline-last.json")
        try Data(#"{"rate_limits": {"seven_day": {"used_percentage": 40, "resets_at": 1797645600}}}"#.utf8).write(to: statusline)
        let written = Date(timeIntervalSince1970: 1_797_600_000)
        try FileManager.default.setAttributes([.modificationDate: written], ofItemAtPath: statusline.path)

        let snapshot = QuotaReader(home: home).read(account, now: written)

        #expect(snapshot.email == "a@b.c")
        #expect(try snapshot.result.get().map(\.usedPercent) == [40])
        #expect(snapshot.recordedAt == written)
    }

    @Test func elapsedResetMeansFullLimit() throws {
        let home = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: home) }
        let account = try makeClaudeAccount(in: home, ".claude-second", metadata: #"{"oauthAccount": {}}"#)
        try Data(#"{"rate_limits": {"five_hour": {"used_percentage": 90, "resets_at": 1000}}}"#.utf8)
            .write(to: account.configDir.appendingPathComponent("statusline-last.json"))

        let window = try QuotaReader(home: home).read(account, now: Date(timeIntervalSince1970: 2000)).result.get()[0]
        #expect(window.remainingPercent == 100)
        #expect(window.resetsAt == Date(timeIntervalSince1970: 1000))
    }

    @Test func claudeWithoutStatuslineFile() throws {
        let home = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: home) }
        let account = try makeClaudeAccount(in: home, ".claude-second", metadata: #"{"oauthAccount": {"subscriptionCreatedAt": "2026-12-11T09:37:51Z"}}"#)

        let snapshot = QuotaReader(home: home).read(account)
        #expect(snapshot.result.failure == .statuslineNotConfigured)
        #expect(snapshot.subscriptionStart != nil)
    }

    @Test func claudeWithoutLogin() throws {
        let home = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: home) }
        let account = try makeClaudeAccount(in: home, ".claude-second", metadata: #"{"projects": {}}"#)
        #expect(QuotaReader(home: home).read(account).result.failure == .notLoggedIn)
    }

    @Test func codexStates() throws {
        let home = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: home) }
        let dir = home.appendingPathComponent(".codex-second")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let account = Account(provider: .codex, configDir: dir, isDefault: false)
        let reader = QuotaReader(home: home)

        #expect(reader.read(account).result.failure == .notLoggedIn)

        try Data(#"{"tokens": {"access_token": "a"}}"#.utf8).write(to: dir.appendingPathComponent("auth.json"))
        #expect(reader.read(account).result.failure == .noUsageData)
    }
}

@Suite struct BillingTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    func day(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    @Test func nextChargeIsOneMonthAfterRecentAnchor() {
        #expect(BillingEstimate.nextMonthlyCharge(anchor: day(2026, 11, 5, hour: 20), now: day(2026, 11, 20), calendar: calendar) == day(2026, 12, 5))
        #expect(BillingEstimate.nextMonthlyCharge(anchor: day(2026, 12, 11), now: day(2026, 12, 18), calendar: calendar) == day(2027, 1, 11))
    }

    @Test func nextChargeSkipsMonthsAlreadyPaid() {
        #expect(BillingEstimate.nextMonthlyCharge(anchor: day(2026, 11, 5), now: day(2026, 12, 18), calendar: calendar) == day(2027, 1, 5))
        #expect(BillingEstimate.nextMonthlyCharge(anchor: day(2024, 3, 10), now: day(2026, 12, 18), calendar: calendar) == day(2027, 1, 10))
    }

    @Test func chargeDayItselfCountsAsUpcoming() {
        #expect(BillingEstimate.nextMonthlyCharge(anchor: day(2026, 11, 18), now: day(2026, 12, 18, hour: 23), calendar: calendar) == day(2026, 12, 18))
        // Paid today: the next charge is a month later.
        #expect(BillingEstimate.nextMonthlyCharge(anchor: day(2026, 12, 18), now: day(2026, 12, 18, hour: 10), calendar: calendar) == day(2027, 1, 18))
    }

    @Test func endOfMonthAnchorDoesNotDrift() {
        let anchor = day(2027, 1, 31)
        #expect(BillingEstimate.nextMonthlyCharge(anchor: anchor, now: day(2027, 2, 10), calendar: calendar) == day(2027, 2, 28))
        #expect(BillingEstimate.nextMonthlyCharge(anchor: anchor, now: day(2027, 3, 1), calendar: calendar) == day(2027, 3, 31))
    }

    @Test func estimatePrefersUserLastPayment() {
        let start = day(2026, 11, 5)
        let paid = day(2026, 12, 9)
        let now = day(2026, 12, 18)

        #expect(BillingEstimate.next(subscriptionStart: start, lastPayment: nil, now: now, calendar: calendar)
            == BillingDate(date: day(2027, 1, 5), basis: .subscriptionStart(start)))
        #expect(BillingEstimate.next(subscriptionStart: start, lastPayment: paid, now: now, calendar: calendar)
            == BillingDate(date: day(2027, 1, 9), basis: .lastPayment(paid)))
        // Codex has no subscription start: only an entered payment gives a date.
        #expect(BillingEstimate.next(subscriptionStart: nil, lastPayment: paid, now: now, calendar: calendar)?.date == day(2027, 1, 9))
        #expect(BillingEstimate.next(subscriptionStart: nil, lastPayment: nil, now: now, calendar: calendar) == nil)
    }

    @Test func previousChargeIsOneMonthEarlier() {
        #expect(BillingEstimate.previousMonthlyCharge(before: day(2027, 1, 5), calendar: calendar) == day(2026, 12, 5))
    }
}

@Suite struct DiscoveryTests {
    @Test func findsClaudeAndCodexConfigDirs() throws {
        let home = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: home) }
        let fm = FileManager.default
        func dir(_ name: String, files: [String] = []) throws {
            let url = home.appendingPathComponent(name)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            for file in files { fm.createFile(atPath: url.appendingPathComponent(file).path, contents: Data()) }
        }
        try dir(".claude")
        try dir(".claude-second", files: [".claude.json"])
        try dir(".claude-unrelated")
        try dir(".codex", files: ["auth.json"])
        try dir(".codex-second", files: ["config.toml"])
        try dir(".codex-backup")
        try dir(".config")
        fm.createFile(atPath: home.appendingPathComponent(".claude.json.backup").path, contents: Data())

        let accounts = AccountDiscovery.discover(home: home)

        #expect(accounts.map(\.displayPath) == ["~/.claude", "~/.claude-second", "~/.codex", "~/.codex-second"])
        #expect(accounts.map(\.isDefault) == [true, false, true, false])
        #expect(accounts.map(\.cliCommand) == [
            "claude",
            "CLAUDE_CONFIG_DIR=~/.claude-second claude",
            "codex",
            "CODEX_HOME=~/.codex-second codex",
        ])
    }
}

@Suite struct AccountOrderTests {
    let home = URL(fileURLWithPath: "/Users/test")

    func account(_ provider: Provider, _ dir: String) -> Account {
        Account(provider: provider, configDir: home.appendingPathComponent(dir), isDefault: !dir.contains("-"))
    }

    var discovered: [Account] {
        [account(.claude, ".claude"), account(.claude, ".claude-work"), account(.codex, ".codex")]
    }

    @Test func withoutSavedOrderKeepsDiscoveryOrder() {
        #expect(AccountOrder.apply([], to: discovered) == discovered)
    }

    @Test func savedOrderWins() {
        let saved = [account(.codex, ".codex"), account(.claude, ".claude-work"), account(.claude, ".claude")].map(\.id)
        #expect(AccountOrder.apply(saved, to: discovered).map(\.displayPath) == ["~/.codex", "~/.claude-work", "~/.claude"])
    }

    @Test func newAccountsGoLastAndMissingOnesAreSkipped() {
        let saved = [account(.codex, ".codex"), account(.codex, ".codex-gone"), account(.claude, ".claude")].map(\.id)
        #expect(AccountOrder.apply(saved, to: discovered).map(\.displayPath) == ["~/.codex", "~/.claude", "~/.claude-work"])
    }

    @Test func duplicateSavedIDsUseFirstPosition() {
        let saved = [account(.claude, ".claude-work"), account(.codex, ".codex"), account(.claude, ".claude-work")].map(\.id)
        #expect(AccountOrder.apply(saved, to: discovered).map(\.displayPath) == ["~/.claude-work", "~/.codex", "~/.claude"])
    }
}

@Suite struct TextTests {
    let now = Date(timeIntervalSince1970: 1_797_600_000) // 2026-12-18 13:20 UTC
    let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    @Test func resetText() {
        #expect(QuotaText.reset(at: now.addingTimeInterval(-5), now: now) == "лимит уже обновился")
        #expect(QuotaText.reset(at: now.addingTimeInterval(30), now: now) == "сброс через 1 мин")
        #expect(QuotaText.reset(at: now.addingTimeInterval(59 * 60), now: now) == "сброс через 59 мин")
        #expect(QuotaText.reset(at: now.addingTimeInterval(2 * 3600 + 10 * 60), now: now) == "сброс через 2 ч 10 мин")

        let later = QuotaText.reset(at: now.addingTimeInterval(36 * 3600), now: now, timeZone: utc.timeZone)
        #expect(later.hasPrefix("сброс "))
        #expect(later.contains("20"))
        #expect(later.contains("01:20"))
    }

    @Test func recordedAtText() {
        #expect(QuotaText.recordedAt(now.addingTimeInterval(-600), now: now, calendar: utc) == "актуально на 13:10")
        let yesterday = QuotaText.recordedAt(now.addingTimeInterval(-24 * 3600), now: now, calendar: utc)
        #expect(yesterday.hasPrefix("актуально на 17 дек."))
        #expect(yesterday.hasSuffix("13:20"))
    }

    @Test func billingTexts() {
        let date = Date(timeIntervalSince1970: 1_798_015_070) // 2026-12-23 08:37 UTC
        let start = Date(timeIntervalSince1970: 1_793_910_141) // 2026-11-05 20:22 UTC

        #expect(QuotaText.billingTitle(BillingDate(date: date, basis: .subscriptionStart(start)), timeZone: utc.timeZone) == "Списание ≈ 23 дек.")
        #expect(QuotaText.billingTitle(BillingDate(date: date, basis: .lastPayment(start)), timeZone: utc.timeZone) == "Списание 23 дек.")
        #expect(QuotaText.billingBasis(.subscriptionStart(start), timeZone: utc.timeZone) == "оценка от даты оформления 5 нояб.")
        #expect(QuotaText.billingBasis(.lastPayment(date), timeZone: utc.timeZone) == "раз в месяц от оплаты 23 дек.")
    }

    @Test func daysUntilText() {
        #expect(QuotaText.daysUntil(now.addingTimeInterval(3600), now: now, calendar: utc) == "сегодня")
        #expect(QuotaText.daysUntil(now.addingTimeInterval(24 * 3600), now: now, calendar: utc) == "завтра")
        #expect(QuotaText.daysUntil(now.addingTimeInterval(5 * 24 * 3600), now: now, calendar: utc) == "через 5 дн.")
        #expect(QuotaText.daysUntil(now.addingTimeInterval(-2 * 24 * 3600), now: now, calendar: utc) == "2 дн. назад")
    }

    @Test func errorCommands() {
        let claude2 = Account(provider: .claude, configDir: URL(fileURLWithPath: "/Users/test/.claude-second"), isDefault: false)
        let codex = Account(provider: .codex, configDir: URL(fileURLWithPath: "/Users/test/.codex"), isDefault: true)

        #expect(QuotaText.command(for: .noUsageData, account: claude2) == "CLAUDE_CONFIG_DIR=~/.claude-second claude")
        #expect(QuotaText.command(for: .notLoggedIn, account: claude2) == "CLAUDE_CONFIG_DIR=~/.claude-second claude auth login")
        #expect(QuotaText.command(for: .notLoggedIn, account: codex) == "codex login")
        #expect(QuotaText.command(for: .statuslineNotConfigured, account: claude2) == "CLAUDE_CONFIG_DIR=~/.claude-second claude")
        #expect(QuotaText.command(for: .invalidData("x"), account: codex) == nil)
    }
}

// MARK: - Helpers

func makeTempDir() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("quotabar-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func makeClaudeAccount(in home: URL, _ name: String, metadata: String) throws -> Account {
    let dir = home.appendingPathComponent(name)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try Data(metadata.utf8).write(to: dir.appendingPathComponent(".claude.json"))
    return Account(provider: .claude, configDir: dir, isDefault: false)
}

extension Result {
    var failure: Failure? {
        if case .failure(let error) = self { return error }
        return nil
    }
}

private func makeJWT(_ claims: [String: Any]) -> String {
    let payload = try! JSONSerialization.data(withJSONObject: claims)
    let encoded = payload.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
    return "eyJhbGciOiJub25lIn0.\(encoded).sig"
}
