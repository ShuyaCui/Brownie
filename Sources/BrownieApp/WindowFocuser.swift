import AppKit
import BrownieCore
import Foundation

enum WindowFocuser {
    private static let antigravityCandidates = [
        "com.google.antigravity",
        "Antigravity",
        "Google Antigravity",
        "com.google.antigravity-ide",
        "Antigravity IDE"
    ]

    private static let appAliases: [String: [String]] = [
        "antigravity": antigravityCandidates,
        "antigravity ide": ["com.google.antigravity-ide", "Antigravity IDE"],
        "codex": ["Codex", "com.openai.codex"],
        "ghostty": ["com.mitchellh.ghostty", "Ghostty"],
        "iterm": ["com.googlecode.iterm2", "iTerm2"],
        "iterm2": ["com.googlecode.iterm2", "iTerm2"],
        "warp": ["dev.warp.Warp-Stable", "Warp"],
        "terminal": ["com.apple.Terminal", "Terminal"],
        "cursor": ["com.todesktop.230313mzl4w4u92", "Cursor"],
        "vscode": ["com.microsoft.VSCode", "Visual Studio Code"],
        "code": ["com.microsoft.VSCode", "Visual Studio Code"],
        "visual studio code": ["com.microsoft.VSCode", "Visual Studio Code"],
        "google chrome": ["com.google.Chrome", "Google Chrome"],
        "chrome": ["com.google.Chrome", "Google Chrome"],
        "arc": ["company.thebrowser.Browser", "Arc"],
        "microsoft edge": ["com.microsoft.edgemac", "Microsoft Edge"],
        "edge": ["com.microsoft.edgemac", "Microsoft Edge"],
        "brave": ["com.brave.Browser", "Brave Browser"],
        "brave browser": ["com.brave.Browser", "Brave Browser"],
        "safari": ["com.apple.Safari", "Safari"]
    ]

    enum FocusOutcome: Equatable {
        case openedDeepLink(URL)
        case activatedApp
        case revealedInFinder
        case none
    }

    @MainActor
    @discardableResult
    static func focus(session: SessionRecord) -> FocusOutcome {
        if let url = DeepLinkBuilder.resolveURL(
            source: session.source,
            sessionId: session.id,
            targetApp: session.targetApp,
            explicitURL: session.deepLinkURL
        ) {
            let scheme = url.scheme?.lowercased() ?? ""
            let isWebURL = scheme == "http" || scheme == "https"
            let hasHandler = isWebURL || (NSWorkspace.shared.urlForApplication(toOpen: url) != nil)
            if hasHandler && NSWorkspace.shared.open(url) {
                return .openedDeepLink(url)
            }
        }

        return focus(targetApp: session.targetApp, source: session.source, cwd: session.cwd)
    }

    @MainActor
    @discardableResult
    static func focus(targetApp: String?, source: AgentSource, cwd: String?) -> FocusOutcome {
        let candidates = buildCandidates(targetApp: targetApp, source: source)
        let runningApps = NSWorkspace.shared.runningApplications

        if let match = findMatchingRunningApp(candidates: candidates, in: runningApps) {
            activate(match)
            return .activatedApp
        }

        if let targetApp = sanitized(targetApp), launchApp(namedOrBundleID: targetApp) {
            return .activatedApp
        }

        let primaryLaunchCandidates: [String]
        switch source {
        case .antigravity:
            primaryLaunchCandidates = [
                "com.google.antigravity",
                "com.google.antigravity-ide",
                "Antigravity",
                "Google Antigravity",
                "Antigravity IDE"
            ]
        case .codex:
            primaryLaunchCandidates = ["com.openai.codex", "Codex"]
        }

        for candidate in primaryLaunchCandidates where launchApp(namedOrBundleID: candidate) {
            return .activatedApp
        }

        if source == .antigravity,
           let webURL = URL(string: "https://antigravity.google.com"),
           NSWorkspace.shared.open(webURL) {
            return .openedDeepLink(webURL)
        }

        if revealInFinder(cwd: cwd) {
            return .revealedInFinder
        }
        return .none
    }

    // MARK: - Candidate Resolution

    private static func buildCandidates(targetApp: String?, source: AgentSource) -> [String] {
        var raw: [String] = []
        if let target = sanitized(targetApp) {
            raw.append(target)
            if let mapped = appAliases[target.lowercased()] {
                raw.append(contentsOf: mapped)
            }
        }

        switch source {
        case .antigravity:
            raw.append(contentsOf: antigravityCandidates)
        case .codex:
            raw.append(contentsOf: [
                "Codex",
                "com.openai.codex",
                "Ghostty",
                "com.mitchellh.ghostty",
                "iTerm2",
                "com.googlecode.iterm2",
                "Warp",
                "dev.warp.Warp-Stable",
                "Terminal",
                "com.apple.Terminal",
                "Cursor",
                "com.todesktop.230313mzl4w4u92",
                "Visual Studio Code",
                "com.microsoft.VSCode"
            ])
        }

        var seen = Set<String>()
        var unique: [String] = []
        for entry in raw {
            let key = entry.lowercased()
            if seen.insert(key).inserted {
                unique.append(entry)
            }
        }
        return unique
    }

    private static func findMatchingRunningApp(
        candidates: [String],
        in runningApps: [NSRunningApplication]
    ) -> NSRunningApplication? {
        let regularApps = runningApps.filter { $0.activationPolicy == .regular }
        let searchPools = [regularApps, runningApps]

        for pool in searchPools {
            for candidate in candidates {
                let needle = candidate.lowercased()
                if let exactBundle = pool.first(where: { $0.bundleIdentifier?.lowercased() == needle }) {
                    return exactBundle
                }
                if let exactName = pool.first(where: { $0.localizedName?.lowercased() == needle }) {
                    return exactName
                }
                if let exactExecutable = pool.first(where: {
                    $0.bundleURL?.deletingPathExtension().lastPathComponent.lowercased() == needle
                }) {
                    return exactExecutable
                }
            }
        }

        // Relaxed substring fallback for longer display names.
        for candidate in candidates where candidate.count >= 3 {
            let needle = candidate.lowercased()
            if let partial = regularApps.first(where: {
                ($0.localizedName?.lowercased().contains(needle) ?? false) ||
                ($0.bundleIdentifier?.lowercased().contains(needle) ?? false)
            }) {
                return partial
            }
        }

        return nil
    }

    // MARK: - Activation & Fallbacks

    @MainActor
    private static func activate(_ app: NSRunningApplication) {
        if app.isHidden {
            _ = app.unhide()
        }
        if let bundleURL = app.bundleURL {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            config.createsNewApplicationInstance = false
            NSWorkspace.shared.openApplication(at: bundleURL, configuration: config, completionHandler: nil)
        }
        NSApplication.shared.yieldActivation(to: app)
        _ = app.activate(options: [.activateAllWindows])
    }

    @MainActor
    private static func launchApp(namedOrBundleID identifier: String) -> Bool {
        let workspace = NSWorkspace.shared
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true

        var candidateIDs = [identifier]
        if let aliases = appAliases[identifier.lowercased()] {
            candidateIDs.append(contentsOf: aliases)
        }

        for candidate in candidateIDs where candidate.contains(".") {
            if let url = workspace.urlForApplication(withBundleIdentifier: candidate) {
                workspace.openApplication(at: url, configuration: config, completionHandler: nil)
                return true
            }
        }

        let appDirs = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        ]

        let targetLower = identifier.lowercased().replacingOccurrences(of: ".app", with: "")
        for dir in appDirs {
            let direct = dir.appendingPathComponent("\(identifier).app", isDirectory: true)
            if FileManager.default.fileExists(atPath: direct.path) {
                workspace.openApplication(at: direct, configuration: config, completionHandler: nil)
                return true
            }
            if let entries = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) {
                if let match = entries.first(where: {
                    $0.pathExtension.lowercased() == "app" &&
                    $0.deletingPathExtension().lastPathComponent.lowercased() == targetLower
                }) {
                    workspace.openApplication(at: match, configuration: config, completionHandler: nil)
                    return true
                }
            }
        }

        return false
    }

    @MainActor
    private static func revealInFinder(cwd: String?) -> Bool {
        guard let rawPath = sanitized(cwd) else { return false }
        let expanded = (rawPath as NSString).expandingTildeInPath
        let fm = FileManager.default

        var targetURL = URL(fileURLWithPath: expanded)
        if !fm.fileExists(atPath: targetURL.path) {
            let parent = targetURL.deletingLastPathComponent()
            guard fm.fileExists(atPath: parent.path) else { return false }
            targetURL = parent
        }

        NSWorkspace.shared.activateFileViewerSelecting([targetURL])
        return true
    }

    private static func sanitized(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
