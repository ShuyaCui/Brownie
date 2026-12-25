import Foundation

public enum DeepLinkBuilder {
    private static let allowedExplicitSchemes: Set<String> = [
        "http",
        "https",
        "codex",
        "antigravity"
    ]

    private static let pathDisallowedChars = CharacterSet.urlPathAllowed.subtracting(
        CharacterSet(charactersIn: "/")
    )

    private static let forbiddenCodexIdChars = CharacterSet(charactersIn: ":/\\?#")
        .union(.whitespacesAndNewlines)

    public static func resolveURL(
        source: AgentSource,
        sessionId: String,
        targetApp: String?,
        explicitURL: String?
    ) -> URL? {
        if let rawExplicit = sanitized(explicitURL),
           let url = URL(string: rawExplicit),
           let scheme = url.scheme?.lowercased(),
           allowedExplicitSchemes.contains(scheme) {
            return url
        }

        if source == .codex,
           shouldUseCodexDesktopDeepLink(targetApp: targetApp),
           isCodexThreadDeepLinkEligible(sessionId),
           let trimmedId = sanitized(sessionId),
           let encodedId = trimmedId.addingPercentEncoding(withAllowedCharacters: pathDisallowedChars),
           let url = URL(string: "codex://threads/\(encodedId)") {
            return url
        }

        return nil
    }

    public static func detectClientApp(fromEnvironment env: [String: String]) -> String? {
        let candidates = [env["TERM_PROGRAM"], env["LC_TERMINAL"]]
        for raw in candidates {
            guard let normalized = sanitized(raw)?.lowercased() else { continue }
            switch normalized {
            case "ghostty":
                return "Ghostty"
            case "iterm.app", "iterm2":
                return "iTerm2"
            case "warpterminal", "warp":
                return "Warp"
            case "apple_terminal":
                return "Terminal"
            case "vscode":
                return "Visual Studio Code"
            case "cursor":
                return "Cursor"
            default:
                continue
            }
        }
        return nil
    }

    private static func shouldUseCodexDesktopDeepLink(targetApp: String?) -> Bool {
        guard let trimmed = sanitized(targetApp)?.lowercased() else {
            return true
        }
        return trimmed == "codex" || trimmed == "com.openai.codex"
    }

    private static func isCodexThreadDeepLinkEligible(_ sessionId: String) -> Bool {
        guard let trimmed = sanitized(sessionId),
              !trimmed.hasPrefix("demo-"),
              trimmed.rangeOfCharacter(from: forbiddenCodexIdChars) == nil else {
            return false
        }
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
