import Foundation
import Observation
import QuotaCore

@MainActor
@Observable
final class QuotaStore {
    struct Entry: Identifiable {
        let account: Account
        /// Name entered by the user; `nil` shows the service name.
        var name: String?
        var plan: String?
        var email: String?
        /// Last known windows; kept when the CLI has nothing newer (e.g. a fresh session before its first reply).
        var windows: [QuotaWindow] = []
        /// When the CLI recorded `windows`.
        var recordedAt: Date?
        var error: QuotaError?
        var isLoaded = false

        /// Claude: subscription creation date from Claude Code's local metadata.
        var subscriptionStart: Date?
        /// Last payment date entered by the user; takes precedence over `subscriptionStart`.
        var lastPayment: Date?
        var billing: BillingDate?

        var id: String { account.id }
    }

    private(set) var entries: [Entry] = []
    private(set) var isRefreshing = false

    private let reader = QuotaReader()
    private let home = FileManager.default.homeDirectoryForCurrentUser
    private let defaults = UserDefaults.standard
    /// Only local files are read, so refreshing often is cheap.
    private static let refreshInterval: Duration = .seconds(60)

    init() {
        Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: Self.refreshInterval)
            }
        }
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let accounts = AccountOrder.apply(storedOrder(), to: AccountDiscovery.discover(home: home))
        let previous = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        entries = accounts.map {
            previous[$0.id] ?? Entry(account: $0, name: storedName(for: $0), lastPayment: storedLastPayment(for: $0))
        }

        let reader = reader
        let now = Date()
        let snapshots = await withTaskGroup(of: (String, AccountSnapshot).self) { group in
            for account in accounts {
                group.addTask { (account.id, reader.read(account, now: now)) }
            }
            var result: [String: AccountSnapshot] = [:]
            for await (id, snapshot) in group {
                result[id] = snapshot
            }
            return result
        }

        for index in entries.indices {
            guard let snapshot = snapshots[entries[index].id] else { continue }
            entries[index].isLoaded = true
            entries[index].plan = snapshot.plan ?? entries[index].plan
            entries[index].email = snapshot.email ?? entries[index].email
            entries[index].subscriptionStart = snapshot.subscriptionStart ?? entries[index].subscriptionStart
            switch snapshot.result {
            case .success(let windows):
                entries[index].windows = windows
                entries[index].recordedAt = snapshot.recordedAt
                entries[index].error = nil
            case .failure(.noUsageData) where !entries[index].windows.isEmpty:
                // Nothing newer than what is shown; only let elapsed resets through.
                entries[index].windows = entries[index].windows.map { $0.current(at: now) }
                entries[index].error = nil
            case .failure(let error):
                entries[index].error = error
            }
            updateBilling(at: index)
        }
    }

    /// Saves (or clears, with `nil`) the user-entered last payment date.
    func setLastPayment(_ date: Date?, forEntry id: Entry.ID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let key = Self.lastPaymentKey(for: entries[index].account)
        if let date {
            defaults.set(date, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
        entries[index].lastPayment = date
        updateBilling(at: index)
    }

    /// Saves the user-entered name; a blank one is cleared so the service name shows again.
    func setName(_ name: String, forEntry id: Entry.ID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = Self.nameKey(for: entries[index].account)
        if trimmed.isEmpty {
            defaults.removeObject(forKey: key)
            entries[index].name = nil
        } else {
            defaults.set(trimmed, forKey: key)
            entries[index].name = trimmed
        }
    }

    /// Moves an account one place up (`-1`) or down (`1`) and saves the resulting order.
    func moveEntry(_ id: Entry.ID, by offset: Int) {
        guard let from = entries.firstIndex(where: { $0.id == id }), entries.indices.contains(from + offset) else { return }
        entries.swapAt(from, from + offset)
        defaults.set(entries.map(\.id), forKey: Self.orderKey)
    }

    private func updateBilling(at index: Int) {
        entries[index].billing = BillingEstimate.next(
            subscriptionStart: entries[index].subscriptionStart,
            lastPayment: entries[index].lastPayment
        )
    }

    private func storedLastPayment(for account: Account) -> Date? {
        defaults.object(forKey: Self.lastPaymentKey(for: account)) as? Date
    }

    private func storedName(for account: Account) -> String? {
        defaults.string(forKey: Self.nameKey(for: account))
    }

    private func storedOrder() -> [Account.ID] {
        defaults.stringArray(forKey: Self.orderKey) ?? []
    }

    private static func lastPaymentKey(for account: Account) -> String {
        "lastPayment.\(account.id)"
    }

    private static func nameKey(for account: Account) -> String {
        "name.\(account.id)"
    }

    private static let orderKey = "accountOrder"
}
