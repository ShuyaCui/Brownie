import Foundation

public enum BrownieIgnoreTag {
    public static let canonicalTag = "[brownie:ignore]"

    private static let tagRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"\[\s*brownie\s*:\s*ignore\s*\]"#,
        options: [.caseInsensitive]
    )

    public static func matches(_ text: String?, stripBootstrap: Bool = true) -> Bool {
        guard let text, !text.isEmpty else {
            return false
        }

        let candidate = stripBootstrap ? TaskTitleExtractor.stripBootstrapNoise(from: text) : text
        guard !candidate.isEmpty else {
            return false
        }

        guard candidate.range(of: "brownie", options: .caseInsensitive) != nil else {
            return false
        }

        if let regex = tagRegex {
            let range = NSRange(candidate.startIndex..., in: candidate)
            return regex.firstMatch(in: candidate, options: [], range: range) != nil
        }

        return candidate.range(of: canonicalTag, options: .caseInsensitive) != nil
    }
}
