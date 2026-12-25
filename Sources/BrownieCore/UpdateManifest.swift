import Foundation

public struct AppVersionInfo: Codable, Sendable, Equatable {
    public let version: String
    public let build: Int
    public let commit: String

    public var displayLabel: String {
        let trimmedCommit = commit.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedCommit.isEmpty {
            return "v\(version)"
        }
        return "v\(version) (\(trimmedCommit))"
    }

    public init(version: String, build: Int, commit: String = "") {
        self.version = version
        self.build = build
        self.commit = commit
    }
}

public struct UpdateManifest: Codable, Sendable, Equatable {
    public let version: String
    public let build: Int
    public let commit: String
    public let notes: String
    public let downloadURL: String
    public let sha256: String
    public let publishedAt: String?

    public init(
        version: String,
        build: Int,
        commit: String,
        notes: String,
        downloadURL: String,
        sha256: String,
        publishedAt: String? = nil
    ) {
        self.version = version
        self.build = build
        self.commit = commit
        self.notes = notes
        self.downloadURL = downloadURL
        self.sha256 = sha256
        self.publishedAt = publishedAt
    }
}

public enum UpdateComparator {
    public static let defaultManifestURLString = "https://github.com/ShuyaCui/Brownie/releases/latest/download/update.json"

    private static let allowedAssetHosts: Set<String> = [
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com"
    ]

    public static func isValidSHA256Hex(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 64 else { return false }
        return trimmed.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 0x30...0x39, // 0-9
                 0x41...0x46, // A-F
                 0x61...0x66: // a-f
                return true
            default:
                return false
            }
        }
    }

    public static func isAllowedDownloadURL(_ rawURL: String) -> Bool {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https",
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return false
        }

        if host == "github.com" {
            return url.path.hasPrefix("/ShuyaCui/Brownie/releases/")
        }

        return allowedAssetHosts.contains(host)
    }

    public static func isNewer(manifest: UpdateManifest, current: AppVersionInfo) -> Bool {
        guard manifest.build > 0,
              isAllowedDownloadURL(manifest.downloadURL),
              isValidSHA256Hex(manifest.sha256) else {
            return false
        }

        if manifest.build > current.build {
            return true
        }
        if manifest.build < current.build {
            return false
        }
        return compareVersionStrings(manifest.version, current.version) > 0
    }

    public static func compareVersionStrings(_ lhs: String, _ rhs: String) -> Int {
        let leftParts = parseVersionComponents(lhs)
        let rightParts = parseVersionComponents(rhs)
        let count = max(leftParts.count, rightParts.count)
        for index in 0..<count {
            let l = index < leftParts.count ? leftParts[index] : 0
            let r = index < rightParts.count ? rightParts[index] : 0
            if l < r { return -1 }
            if l > r { return 1 }
        }
        return 0
    }

    private static func parseVersionComponents(_ raw: String) -> [Int] {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") {
            text.removeFirst()
        }
        if let suffixIndex = text.firstIndex(where: { $0 == "-" || $0 == "+" }) {
            text = String(text[..<suffixIndex])
        }
        guard !text.isEmpty else { return [0] }
        return text.split(separator: ".").map { part in
            Int(part) ?? 0
        }
    }
}
