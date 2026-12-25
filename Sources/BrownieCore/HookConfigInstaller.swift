import Foundation

public enum HookConfigInstallerError: Error, LocalizedError, Sendable {
    case invalidJSONRoot(URL)

    public var errorDescription: String? {
        switch self {
        case .invalidJSONRoot(let url):
            return "Existing hook config at \(url.path) is not a valid JSON object."
        }
    }
}

public enum HookConfigInstaller {
    private static let antigravityNamespace = "brownie"
    private static let hookMarker = "brownie-hook"
    private static let defaultTimeoutSeconds = 5
    private static let codexSessionEndTimeoutSeconds = 3

    private static let antigravityEvents = ["PreInvocation", "PreToolUse", "PostToolUse", "Stop"]
    private static let codexEvents = ["UserPromptSubmit", "PermissionRequest", "PostToolUse", "Stop", "SessionEnd"]

    private static let safeUnquotedChars = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_./:-"
    )

    public static var antigravityConfigURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/config/hooks.json")
    }

    public static var codexConfigURL: URL {
        if let rawCodexHome = ProcessInfo.processInfo.environment["CODEX_HOME"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !rawCodexHome.isEmpty {
            let expanded = (rawCodexHome as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded, isDirectory: true)
                .appendingPathComponent("hooks.json")
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex/hooks.json")
    }

    public static func defaultHookBinaryPath() -> String {
        let fm = FileManager.default
        let bundledHelper = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/brownie-hook").path
        var candidates: [String] = [bundledHelper]

        if let execDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            candidates.append(execDir.appendingPathComponent("brownie-hook").path)
        } else if let arg0 = CommandLine.arguments.first, !arg0.isEmpty {
            let argURL = URL(fileURLWithPath: arg0)
            candidates.append(argURL.deletingLastPathComponent().appendingPathComponent("brownie-hook").path)
        }

        let cwdURL = URL(fileURLWithPath: fm.currentDirectoryPath)
        candidates.append(cwdURL.appendingPathComponent(".build/release/brownie-hook").path)
        candidates.append(cwdURL.appendingPathComponent(".build/debug/brownie-hook").path)

        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        return bundledHelper
    }

    // MARK: - Antigravity (~/.gemini/config/hooks.json)

    public static func installAntigravity(
        hookBinaryPath: String = defaultHookBinaryPath(),
        configURL: URL = antigravityConfigURL
    ) throws {
        var root = try loadRootDictionary(from: configURL)
        try backupOnceIfNeeded(configURL: configURL)

        let quoted = shellQuote(hookBinaryPath)
        let brownieEntry: [String: Any] = [
            "PreInvocation": [
                antigravityHandler(command: "\(quoted) --source antigravity --event PreInvocation")
            ],
            "PreToolUse": [
                [
                    "matcher": "ask_question",
                    "hooks": [
                        antigravityHandler(command: "\(quoted) --source antigravity --event PreToolUse")
                    ]
                ]
            ],
            "PostToolUse": [
                [
                    "matcher": "ask_question",
                    "hooks": [
                        antigravityHandler(command: "\(quoted) --source antigravity --event PostToolUse")
                    ]
                ]
            ],
            "Stop": [
                antigravityHandler(command: "\(quoted) --source antigravity --event Stop")
            ]
        ]

        root[antigravityNamespace] = brownieEntry
        try writeJSON(root, to: configURL)
    }

    public static func uninstallAntigravity(configURL: URL = antigravityConfigURL) throws {
        guard FileManager.default.fileExists(atPath: configURL.path) else {
            return
        }
        var root = try loadRootDictionary(from: configURL)
        guard root[antigravityNamespace] != nil else {
            return
        }
        try backupOnceIfNeeded(configURL: configURL)
        root.removeValue(forKey: antigravityNamespace)
        try writeJSON(root, to: configURL)
    }

    public static func isAntigravityInstalled(configURL: URL = antigravityConfigURL) -> Bool {
        guard let root = try? loadRootDictionary(from: configURL),
              let brownie = root[antigravityNamespace] as? [String: Any] else {
            return false
        }
        return antigravityEvents.allSatisfy { event in
            guard let entries = brownie[event] as? [Any] else { return false }
            return entries.contains { entryContainsBrownieHook($0) }
        }
    }

    // MARK: - Codex (~/.codex/hooks.json)

    public static func installCodex(
        hookBinaryPath: String = defaultHookBinaryPath(),
        configURL: URL = codexConfigURL
    ) throws {
        var root = try loadRootDictionary(from: configURL)
        try backupOnceIfNeeded(configURL: configURL)

        if root["description"] == nil {
            root["description"] = "Brownie status companion"
        }

        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        let quoted = shellQuote(hookBinaryPath)

        for event in codexEvents {
            let existing = (hooks[event] as? [Any]) ?? []
            var filtered = stripBrownieEntries(from: existing)
            let timeoutSeconds = (event == "SessionEnd") ? codexSessionEndTimeoutSeconds : defaultTimeoutSeconds
            var handler: [String: Any] = [
                "type": "command",
                "command": "\(quoted) --source codex --event \(event)",
                "timeout": timeoutSeconds
            ]
            if event != "SessionEnd" {
                handler["statusMessage"] = "Brownie 状态同步"
            }
            let entry: [String: Any] = [
                "hooks": [handler]
            ]
            filtered.append(entry)
            hooks[event] = filtered
        }

        root["hooks"] = hooks
        try writeJSON(root, to: configURL)
    }

    public static func uninstallCodex(configURL: URL = codexConfigURL) throws {
        guard FileManager.default.fileExists(atPath: configURL.path) else {
            return
        }
        var root = try loadRootDictionary(from: configURL)
        guard var hooks = root["hooks"] as? [String: Any] else {
            return
        }

        var changed = false
        for (event, rawEntries) in hooks {
            guard let entries = rawEntries as? [Any] else { continue }
            guard entries.contains(where: { entryContainsBrownieHook($0) }) else {
                continue
            }
            changed = true
            let filtered = stripBrownieEntries(from: entries)
            if filtered.isEmpty {
                hooks.removeValue(forKey: event)
            } else {
                hooks[event] = filtered
            }
        }

        guard changed else { return }
        try backupOnceIfNeeded(configURL: configURL)
        if hooks.isEmpty {
            root.removeValue(forKey: "hooks")
        } else {
            root["hooks"] = hooks
        }
        try writeJSON(root, to: configURL)
    }

    public static func isCodexInstalled(configURL: URL = codexConfigURL) -> Bool {
        guard let root = try? loadRootDictionary(from: configURL),
              let hooks = root["hooks"] as? [String: Any] else {
            return false
        }
        return codexEvents.allSatisfy { event in
            guard let entries = hooks[event] as? [Any] else { return false }
            return entries.contains { entryContainsBrownieHook($0) }
        }
    }

    // MARK: - Helpers

    private static func antigravityHandler(command: String) -> [String: Any] {
        [
            "command": command,
            "timeout": defaultTimeoutSeconds
        ]
    }

    private static func shellQuote(_ path: String) -> String {
        guard !path.isEmpty else { return "''" }
        if path.rangeOfCharacter(from: safeUnquotedChars.inverted) == nil {
            return path
        }
        let escaped = path.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }

    private static func entryContainsBrownieHook(_ entry: Any) -> Bool {
        guard let dict = entry as? [String: Any] else { return false }
        if let command = dict["command"] as? String, command.contains(hookMarker) {
            return true
        }
        if let nested = dict["hooks"] as? [Any] {
            return nested.contains { entryContainsBrownieHook($0) }
        }
        return false
    }

    private static func stripBrownieEntries(from entries: [Any]) -> [Any] {
        var result: [Any] = []
        result.reserveCapacity(entries.count)

        for entry in entries {
            guard var dict = entry as? [String: Any] else {
                result.append(entry)
                continue
            }

            if let nested = dict["hooks"] as? [Any] {
                let remaining = nested.filter { !entryContainsBrownieHook($0) }
                if !remaining.isEmpty {
                    dict["hooks"] = remaining
                    result.append(dict)
                }
                continue
            }

            if let command = dict["command"] as? String, command.contains(hookMarker) {
                continue
            }

            result.append(dict)
        }

        return result
    }

    private static func backupOnceIfNeeded(configURL: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: configURL.path) else {
            return
        }
        let backupURL = configURL
            .deletingLastPathComponent()
            .appendingPathComponent("\(configURL.lastPathComponent).brownie.bak")
        guard !fm.fileExists(atPath: backupURL.path) else {
            return
        }
        try fm.copyItem(at: configURL, to: backupURL)
    }

    private static func loadRootDictionary(from configURL: URL) throws -> [String: Any] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: configURL.path) else {
            return [:]
        }
        let data = try Data(contentsOf: configURL)
        if let text = String(data: data, encoding: .utf8),
           text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return [:]
        }
        do {
            let object = try JSONSerialization.jsonObject(with: data, options: [])
            guard let dict = object as? [String: Any] else {
                throw HookConfigInstallerError.invalidJSONRoot(configURL)
            }
            return dict
        } catch let error as HookConfigInstallerError {
            throw error
        } catch {
            throw HookConfigInstallerError.invalidJSONRoot(configURL)
        }
    }

    private static func writeJSON(_ object: [String: Any], to configURL: URL) throws {
        let parentURL = configURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentURL, withIntermediateDirectories: true)
        var data = try JSONSerialization.data(
            withJSONObject: object,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        data.append(0x0A)
        try data.write(to: configURL, options: .atomic)
    }
}
