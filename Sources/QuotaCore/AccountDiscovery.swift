import Foundation

/// Finds CLI accounts by config directory naming:
/// `~/.claude` and `~/.claude-*` (used via `CLAUDE_CONFIG_DIR`),
/// `~/.codex` and `~/.codex-*` (used via `CODEX_HOME`).
public enum AccountDiscovery {
    public static func discover(home: URL, fileManager: FileManager = .default) -> [Account] {
        let names = (try? fileManager.contentsOfDirectory(atPath: home.path)) ?? []
        var accounts: [Account] = []

        for name in names {
            let dir = home.appendingPathComponent(name, isDirectory: true)
            guard isDirectory(dir, fileManager) else { continue }

            if name == ".claude" {
                accounts.append(Account(provider: .claude, configDir: dir, isDefault: true))
            } else if name.hasPrefix(".claude-"), containsAny(dir, [".claude.json"], fileManager) {
                accounts.append(Account(provider: .claude, configDir: dir, isDefault: false))
            } else if name == ".codex" {
                accounts.append(Account(provider: .codex, configDir: dir, isDefault: true))
            } else if name.hasPrefix(".codex-"), containsAny(dir, ["auth.json", "config.toml"], fileManager) {
                accounts.append(Account(provider: .codex, configDir: dir, isDefault: false))
            }
        }

        return accounts.sorted { lhs, rhs in
            if lhs.provider != rhs.provider { return lhs.provider == .claude }
            if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
            return lhs.configDir.lastPathComponent < rhs.configDir.lastPathComponent
        }
    }

    private static func isDirectory(_ url: URL, _ fileManager: FileManager) -> Bool {
        var isDir: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    private static func containsAny(_ dir: URL, _ files: [String], _ fileManager: FileManager) -> Bool {
        files.contains { fileManager.fileExists(atPath: dir.appendingPathComponent($0).path) }
    }
}
