import Foundation

public enum TaskTitleExtractor {
    public static let defaultFallbackTitle = "新任务"

    public static func extract(prompt: String?, cwd: String?, maxLength: Int = 20) -> String {
        let effectiveMax = max(1, maxLength)

        if let prompt = prompt {
            let cleaned = cleanPrompt(prompt)
            if !cleaned.isEmpty {
                return truncate(cleaned, maxLength: effectiveMax)
            }
        }

        if let cwd = cwd?.trimmingCharacters(in: .whitespacesAndNewlines), !cwd.isEmpty {
            let component = URL(fileURLWithPath: cwd).lastPathComponent
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !component.isEmpty && component != "/" {
                return truncate(component, maxLength: effectiveMax)
            }
        }

        return defaultFallbackTitle
    }

    private static func cleanPrompt(_ prompt: String) -> String {
        let withoutFences = stripFencedCodeBlocks(from: prompt)
        let lines = withoutFences
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        var cleanedLines: [String] = []
        cleanedLines.reserveCapacity(lines.count)

        for rawLine in lines {
            var line = stripLeadingMarkdown(rawLine)
            line = line.replacingOccurrences(of: "`", with: "")
            let collapsed = collapseWhitespace(line)
            if !collapsed.isEmpty {
                cleanedLines.append(collapsed)
            }
        }

        return collapseWhitespace(cleanedLines.joined(separator: " "))
    }

    private static func stripFencedCodeBlocks(from text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        var cursor = text.startIndex

        while cursor < text.endIndex {
            guard let openRange = text.range(of: "```", range: cursor..<text.endIndex) else {
                result.append(contentsOf: text[cursor..<text.endIndex])
                break
            }

            result.append(contentsOf: text[cursor..<openRange.lowerBound])
            result.append(" ")

            guard let closeRange = text.range(of: "```", range: openRange.upperBound..<text.endIndex) else {
                // Unclosed code fence: drop trailing code content.
                break
            }

            cursor = closeRange.upperBound
        }

        return result
    }

    private static func stripLeadingMarkdown(_ line: String) -> String {
        var remainder = line[...]

        while true {
            trimLeadingHorizontalWhitespace(&remainder)
            guard !remainder.isEmpty else { break }

            // Headings: one or more '#' followed by whitespace or end of line.
            if remainder.first == "#" {
                var idx = remainder.startIndex
                while idx < remainder.endIndex && remainder[idx] == "#" {
                    idx = remainder.index(after: idx)
                }
                if idx == remainder.endIndex {
                    remainder = remainder[idx...]
                    break
                }
                if isHorizontalWhitespace(remainder[idx]) {
                    remainder = remainder[idx...]
                    continue
                }
            }

            // Blockquote: '>' followed by whitespace or end of line.
            if remainder.first == ">" {
                let next = remainder.index(after: remainder.startIndex)
                if next == remainder.endIndex || isHorizontalWhitespace(remainder[next]) {
                    remainder = remainder[next...]
                    continue
                }
            }

            // Task checkbox: '[ ]', '[x]', '[X]' followed by whitespace or end of line.
            if remainder.hasPrefix("[ ]") || remainder.hasPrefix("[x]") || remainder.hasPrefix("[X]") {
                let afterBox = remainder.index(remainder.startIndex, offsetBy: 3)
                if afterBox == remainder.endIndex || isHorizontalWhitespace(remainder[afterBox]) {
                    remainder = remainder[afterBox...]
                    continue
                }
            }

            // Unordered list bullet: '-', '*', '+' followed by whitespace or end of line.
            if let first = remainder.first, first == "-" || first == "*" || first == "+" {
                let next = remainder.index(after: remainder.startIndex)
                if next == remainder.endIndex || isHorizontalWhitespace(remainder[next]) {
                    remainder = remainder[next...]
                    continue
                }
            }

            // Ordered list marker: ASCII digits followed by '.' or ')' and whitespace.
            if let afterMarker = orderedListMarkerEnd(in: remainder) {
                remainder = remainder[afterMarker...]
                continue
            }

            break
        }

        return String(remainder)
    }

    private static func orderedListMarkerEnd(in text: Substring) -> Substring.Index? {
        var idx = text.startIndex
        var digitCount = 0
        while idx < text.endIndex, let scalar = text[idx].unicodeScalars.first,
              text[idx].unicodeScalars.count == 1,
              (0x30...0x39).contains(scalar.value) {
            digitCount += 1
            idx = text.index(after: idx)
        }
        guard digitCount > 0, idx < text.endIndex else { return nil }
        let punct = text[idx]
        guard punct == "." || punct == ")" else { return nil }
        let afterPunct = text.index(after: idx)
        guard afterPunct < text.endIndex, isHorizontalWhitespace(text[afterPunct]) else {
            return nil
        }
        return afterPunct
    }

    private static func trimLeadingHorizontalWhitespace(_ text: inout Substring) {
        while let first = text.first, isHorizontalWhitespace(first) {
            text = text.dropFirst()
        }
    }

    private static func isHorizontalWhitespace(_ ch: Character) -> Bool {
        ch == " " || ch == "\t" || ch == "\u{3000}"
    }

    private static func collapseWhitespace(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func truncate(_ text: String, maxLength: Int) -> String {
        guard text.count > maxLength else {
            return text
        }
        if maxLength == 1 {
            return "…"
        }

        let targetCount = maxLength - 1
        var prefixText = String(text.prefix(targetCount))

        // Prefer breaking at a space in the latter portion for cleaner word boundaries.
        let minWordBreakOffset = Int(Double(targetCount) * 0.6)
        let cutoffIndex = text.index(text.startIndex, offsetBy: targetCount)
        if cutoffIndex < text.endIndex && !text[cutoffIndex].isWhitespace {
            if let lastSpace = prefixText.lastIndex(where: { $0.isWhitespace }) {
                let offset = prefixText.distance(from: prefixText.startIndex, to: lastSpace)
                if offset >= minWordBreakOffset {
                    prefixText = String(prefixText[..<lastSpace])
                }
            }
        }

        let trimmed = prefixText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return String(text.prefix(targetCount)) + "…"
        }
        return trimmed + "…"
    }
}
