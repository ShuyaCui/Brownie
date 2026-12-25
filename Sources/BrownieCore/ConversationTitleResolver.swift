import Foundation
#if canImport(SQLite3)
import SQLite3
#endif

public struct TitleLookupRequest: Sendable, Equatable {
    public let sessionId: String
    public let source: AgentSource
    public let transcriptPath: String?

    public init(sessionId: String, source: AgentSource, transcriptPath: String? = nil) {
        self.sessionId = sessionId
        self.source = source
        self.transcriptPath = transcriptPath
    }
}

public struct ResolvedConversationTitle: Sendable, Equatable {
    public let title: String
    public let source: TitleSource

    public init(title: String, source: TitleSource) {
        self.title = title
        self.source = source
    }
}

public enum AntigravityRuntimeState: String, Sendable, Equatable {
    case running
    case idle
}

public struct ResolvedConversationMetadata: Sendable, Equatable {
    public let title: ResolvedConversationTitle?
    public let antigravityRuntimeState: AntigravityRuntimeState?

    public init(
        title: ResolvedConversationTitle? = nil,
        antigravityRuntimeState: AntigravityRuntimeState? = nil
    ) {
        self.title = title
        self.antigravityRuntimeState = antigravityRuntimeState
    }
}

public actor ConversationTitleResolver {
    private struct SessionIndexCacheEntry {
        let modificationDate: Date?
        let fileSize: UInt64
        let fileNumber: UInt64?
        let titles: [String: String]
    }

    private let homeDirectory: URL
    private let environment: [String: String]
    private var sessionIndexCache: [String: SessionIndexCacheEntry] = [:]

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.homeDirectory = homeDirectory
        self.environment = environment
    }

    public func resolve(_ request: TitleLookupRequest) -> ResolvedConversationTitle? {
        switch request.source {
        case .codex:
            return resolveCodex(request)
        case .antigravity:
            return resolveAntigravity(request)
        }
    }

    public func resolveBatch(_ requests: [TitleLookupRequest]) -> [String: ResolvedConversationTitle] {
        var results: [String: ResolvedConversationTitle] = [:]
        results.reserveCapacity(requests.count)
        for request in requests {
            if let resolved = resolve(request) {
                results[request.sessionId] = resolved
            }
        }
        return results
    }

    public func resolveMetadata(_ request: TitleLookupRequest) -> ResolvedConversationMetadata {
        let title = resolve(request)
        #if canImport(SQLite3)
        let runtimeState: AntigravityRuntimeState? = {
            guard request.source == .antigravity else { return nil }
            let dataDirs = Self.resolveAntigravityDataDirs(
                transcriptPath: request.transcriptPath,
                environment: environment,
                homeDirectory: homeDirectory
            )
            for dir in dataDirs {
                let dbURL = dir.appendingPathComponent("conversation_summaries.db")
                if let state = Self.queryAntigravityRuntimeState(at: dbURL, conversationId: request.sessionId) {
                    return state
                }
            }
            return nil
        }()
        #else
        let runtimeState: AntigravityRuntimeState? = nil
        #endif
        return ResolvedConversationMetadata(title: title, antigravityRuntimeState: runtimeState)
    }

    public func resolveMetadataBatch(_ requests: [TitleLookupRequest]) -> [String: ResolvedConversationMetadata] {
        var results: [String: ResolvedConversationMetadata] = [:]
        results.reserveCapacity(requests.count)
        for request in requests {
            let meta = resolveMetadata(request)
            if meta.title != nil || meta.antigravityRuntimeState != nil {
                results[request.sessionId] = meta
            }
        }
        return results
    }

    // MARK: - Codex Resolution

    private func resolveCodex(_ request: TitleLookupRequest) -> ResolvedConversationTitle? {
        let codexHomes = Self.resolveCodexHomes(
            transcriptPath: request.transcriptPath,
            environment: environment,
            homeDirectory: homeDirectory
        )

        for home in codexHomes {
            let indexURL = home.appendingPathComponent("session_index.jsonl")
            if let indexMap = loadCodexSessionIndex(at: indexURL),
               let name = indexMap[request.sessionId] {
                return ResolvedConversationTitle(title: name, source: .canonical)
            }
        }

        var bestFallback: ResolvedConversationTitle?

        #if canImport(SQLite3)
        let dbURLs = Self.discoverCodexStateDatabases(
            codexHomes: codexHomes,
            environment: environment,
            homeDirectory: homeDirectory
        )
        for dbURL in dbURLs {
            guard let resolved = Self.queryCodexStateDatabase(at: dbURL, sessionId: request.sessionId) else {
                continue
            }
            if resolved.source == .canonical {
                return resolved
            }
            if bestFallback == nil {
                bestFallback = resolved
            }
        }
        #endif

        if let rawTranscript = request.transcriptPath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawTranscript.isEmpty {
            let expanded = Self.expandTilde(rawTranscript, homeDirectory: homeDirectory)
            let rolloutURL = URL(fileURLWithPath: expanded)
            if FileManager.default.fileExists(atPath: rolloutURL.path),
               let rolloutTitle = Self.parseCodexRolloutTitle(from: rolloutURL) {
                if rolloutTitle.source == .canonical {
                    return rolloutTitle
                }
                if bestFallback == nil {
                    bestFallback = rolloutTitle
                }
            }
        }

        return bestFallback
    }

    private func loadCodexSessionIndex(at fileURL: URL) -> [String: String]? {
        let path = fileURL.path
        let fm = FileManager.default
        guard fm.fileExists(atPath: path),
              let attrs = try? fm.attributesOfItem(atPath: path) else {
            sessionIndexCache.removeValue(forKey: path)
            return nil
        }

        let modDate = attrs[.modificationDate] as? Date
        let fileSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let fileNumber = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value

        if let cached = sessionIndexCache[path],
           cached.modificationDate == modDate,
           cached.fileSize == fileSize,
           cached.fileNumber == fileNumber {
            return cached.titles
        }

        guard let data = try? Data(contentsOf: fileURL) else {
            return nil
        }
        let parsed = Self.parseCodexSessionIndex(data: data)
        sessionIndexCache[path] = SessionIndexCacheEntry(
            modificationDate: modDate,
            fileSize: fileSize,
            fileNumber: fileNumber,
            titles: parsed
        )
        return parsed
    }

    // MARK: - Antigravity Resolution

    private func resolveAntigravity(_ request: TitleLookupRequest) -> ResolvedConversationTitle? {
        let dataDirs = Self.resolveAntigravityDataDirs(
            transcriptPath: request.transcriptPath,
            environment: environment,
            homeDirectory: homeDirectory
        )
        let safeId = Self.isSafeSinglePathComponent(request.sessionId)

        if safeId {
            for dir in dataDirs {
                let pbtxtURL = dir
                    .appendingPathComponent("annotations", isDirectory: true)
                    .appendingPathComponent("\(request.sessionId).pbtxt")
                if let data = try? Data(contentsOf: pbtxtURL),
                   let content = String(data: data, encoding: .utf8),
                   let title = Self.parsePbtxtTitle(from: content) {
                    return ResolvedConversationTitle(title: title, source: .canonical)
                }
            }
        }

        #if canImport(SQLite3)
        for dir in dataDirs {
            let dbURL = dir.appendingPathComponent("conversation_summaries.db")
            if let title = Self.queryAntigravitySummariesDatabase(at: dbURL, conversationId: request.sessionId) {
                return ResolvedConversationTitle(title: title, source: .canonical)
            }
        }
        #endif

        for candidateURL in Self.antigravityTranscriptCandidates(
            sessionId: request.sessionId,
            transcriptPath: request.transcriptPath,
            dataDirs: dataDirs,
            homeDirectory: homeDirectory
        ) {
            if let resolved = Self.parseAntigravityTranscriptTitle(from: candidateURL) {
                return resolved
            }
        }

        return nil
    }

    // MARK: - Pure Parsers (Cross-Platform)

    public static func parsePbtxtTitle(from content: String) -> String? {
        let scalars = Array(content.unicodeScalars)
        var index = 0
        var braceDepth = 0
        var atFieldBoundary = true

        while index < scalars.count {
            let ch = scalars[index]

            if ch == "#" {
                while index < scalars.count && scalars[index] != "\n" && scalars[index] != "\r" {
                    index += 1
                }
                atFieldBoundary = true
                continue
            }

            if ch == "{" || ch == "[" || ch == "<" {
                braceDepth += 1
                index += 1
                atFieldBoundary = true
                continue
            }

            if ch == "}" || ch == "]" || ch == ">" {
                braceDepth = max(0, braceDepth - 1)
                index += 1
                atFieldBoundary = true
                continue
            }

            if ch == ";" || ch == "," || ch.properties.isWhitespace {
                index += 1
                atFieldBoundary = true
                continue
            }

            if ch == "\"" || ch == "'" {
                _ = readPbtxtStringLiteral(scalars: scalars, index: &index)
                atFieldBoundary = true
                continue
            }

            if braceDepth == 0 && atFieldBoundary && isIdentifierStart(ch) {
                let start = index
                while index < scalars.count && isIdentifierContinue(scalars[index]) {
                    index += 1
                }
                let identifier = String(String.UnicodeScalarView(scalars[start..<index]))
                if identifier == "title" {
                    skipWhitespace(scalars: scalars, index: &index)
                    if index < scalars.count && scalars[index] == ":" {
                        index += 1
                        skipWhitespace(scalars: scalars, index: &index)
                        if index < scalars.count && (scalars[index] == "\"" || scalars[index] == "'") {
                            var combinedBytes: [UInt8] = []
                            while index < scalars.count && (scalars[index] == "\"" || scalars[index] == "'") {
                                if let chunk = readPbtxtStringLiteral(scalars: scalars, index: &index) {
                                    combinedBytes.append(contentsOf: chunk)
                                }
                                skipWhitespace(scalars: scalars, index: &index)
                            }
                            let decoded = String(decoding: combinedBytes, as: UTF8.self)
                            return TaskTitleExtractor.cleanConversationTitle(decoded)
                        }
                    }
                }
                atFieldBoundary = false
                continue
            }

            index += 1
            atFieldBoundary = false
        }

        return nil
    }

    private static func readPbtxtStringLiteral(scalars: [UnicodeScalar], index: inout Int) -> [UInt8]? {
        guard index < scalars.count else { return nil }
        let quote = scalars[index]
        guard quote == "\"" || quote == "'" else { return nil }
        index += 1

        var bytes: [UInt8] = []
        bytes.reserveCapacity(32)

        while index < scalars.count {
            let ch = scalars[index]
            index += 1

            if ch == quote {
                return bytes
            }

            if ch == "\\" {
                guard index < scalars.count else { break }
                let esc = scalars[index]
                index += 1

                if esc.value >= 0x30 && esc.value <= 0x37 {
                    var octalValue = Int(esc.value - 0x30)
                    var digitsRead = 1
                    while digitsRead < 3 && index < scalars.count {
                        let next = scalars[index]
                        guard next.value >= 0x30 && next.value <= 0x37 else { break }
                        octalValue = (octalValue << 3) | Int(next.value - 0x30)
                        index += 1
                        digitsRead += 1
                    }
                    if octalValue <= 0xFF {
                        bytes.append(UInt8(octalValue))
                    }
                    continue
                }

                switch esc {
                case "a": bytes.append(0x07)
                case "b": bytes.append(0x08)
                case "f": bytes.append(0x0C)
                case "n": bytes.append(0x0A)
                case "r": bytes.append(0x0D)
                case "t": bytes.append(0x09)
                case "v": bytes.append(0x0B)
                case "\\": bytes.append(0x5C)
                case "'": bytes.append(0x27)
                case "\"": bytes.append(0x22)
                case "?": bytes.append(0x3F)
                case "x":
                    var hexValue = 0
                    var digitsRead = 0
                    while digitsRead < 2 && index < scalars.count,
                          let digit = hexDigitValue(scalars[index]) {
                        hexValue = (hexValue << 4) | digit
                        index += 1
                        digitsRead += 1
                    }
                    if digitsRead > 0 {
                        bytes.append(UInt8(hexValue & 0xFF))
                    }
                case "u":
                    appendUnicodeEscape(scalars: scalars, index: &index, digitCount: 4, into: &bytes)
                case "U":
                    appendUnicodeEscape(scalars: scalars, index: &index, digitCount: 8, into: &bytes)
                default:
                    bytes.append(contentsOf: String(esc).utf8)
                }
            } else {
                bytes.append(contentsOf: String(ch).utf8)
            }
        }

        return bytes
    }

    private static func appendUnicodeEscape(
        scalars: [UnicodeScalar],
        index: inout Int,
        digitCount: Int,
        into bytes: inout [UInt8]
    ) {
        var value: UInt32 = 0
        var digitsRead = 0
        while digitsRead < digitCount && index < scalars.count,
              let digit = hexDigitValue(scalars[index]) {
            value = (value << 4) | UInt32(digit)
            index += 1
            digitsRead += 1
        }
        guard digitsRead == digitCount, let scalar = UnicodeScalar(value) else {
            return
        }
        bytes.append(contentsOf: String(scalar).utf8)
    }

    private static func skipWhitespace(scalars: [UnicodeScalar], index: inout Int) {
        while index < scalars.count && scalars[index].properties.isWhitespace {
            index += 1
        }
    }

    private static func isIdentifierStart(_ scalar: UnicodeScalar) -> Bool {
        let v = scalar.value
        return (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A) || v == 0x5F
    }

    private static func isIdentifierContinue(_ scalar: UnicodeScalar) -> Bool {
        let v = scalar.value
        return isIdentifierStart(scalar) || (v >= 0x30 && v <= 0x39)
    }

    private static func hexDigitValue(_ scalar: UnicodeScalar) -> Int? {
        let v = scalar.value
        if v >= 0x30 && v <= 0x39 { return Int(v - 0x30) }
        if v >= 0x41 && v <= 0x46 { return Int(v - 0x41) + 10 }
        if v >= 0x61 && v <= 0x66 { return Int(v - 0x61) + 10 }
        return nil
    }

    public static func parseCodexSessionIndex(data: Data) -> [String: String] {
        guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else {
            return [:]
        }

        var map: [String: String] = [:]
        for rawLine in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty,
                  let lineData = line.data(using: .utf8),
                  let json = (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any] else {
                continue
            }

            guard let id = firstNonEmptyString(in: json, keys: ["id", "session_id", "thread_id"]),
                  let rawName = firstNonEmptyString(in: json, keys: ["thread_name", "title", "name"]),
                  let cleaned = TaskTitleExtractor.cleanConversationTitle(rawName) else {
                continue
            }
            map[id] = cleaned
        }
        return map
    }

    public static func parseCodexRolloutTitle(
        from fileURL: URL,
        maxBytes: Int = 131_072
    ) -> ResolvedConversationTitle? {
        guard let prefixData = readPrefix(of: fileURL, maxBytes: maxBytes) else {
            return nil
        }
        let text = String(decoding: prefixData, as: UTF8.self)

        var firstPromptFallback: ResolvedConversationTitle?
        for rawLine in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty,
                  let lineData = line.data(using: .utf8),
                  let json = (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any],
                  let entryType = json["type"] as? String else {
                continue
            }

            let payload = json["payload"] as? [String: Any]

            if entryType == "session_meta", let payload {
                if let rawName = firstNonEmptyString(in: payload, keys: ["thread_name", "title"]),
                   let cleaned = TaskTitleExtractor.cleanConversationTitle(rawName) {
                    return ResolvedConversationTitle(title: cleaned, source: .canonical)
                }
            } else if firstPromptFallback == nil,
                      entryType == "event_msg",
                      let payload,
                      (payload["type"] as? String) == "user_message",
                      let message = payload["message"] as? String,
                      let promptTitle = TaskTitleExtractor.extractFromPromptOnly(message, maxLength: 40) {
                firstPromptFallback = ResolvedConversationTitle(title: promptTitle, source: .prompt)
            } else if firstPromptFallback == nil,
                      entryType == "response_item",
                      let payload,
                      (payload["type"] as? String) == "message",
                      (payload["role"] as? String) == "user",
                      let messageText = extractCodexMessageText(from: payload["content"]),
                      let promptTitle = TaskTitleExtractor.extractFromPromptOnly(messageText, maxLength: 40) {
                firstPromptFallback = ResolvedConversationTitle(title: promptTitle, source: .prompt)
            }
        }

        return firstPromptFallback
    }

    public static func parseAntigravityTranscriptTitle(
        from fileURL: URL,
        maxBytes: Int = 131_072
    ) -> ResolvedConversationTitle? {
        guard let prefixData = readPrefix(of: fileURL, maxBytes: maxBytes) else {
            return nil
        }
        let text = String(decoding: prefixData, as: UTF8.self)

        for rawLine in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty,
                  let lineData = line.data(using: .utf8),
                  let json = (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any] else {
                continue
            }

            let entryType = (json["type"] as? String)?.uppercased()
            let source = (json["source"] as? String)?.lowercased()
            guard entryType == "USER_INPUT" || source == "user" else {
                continue
            }
            if let content = json["content"] as? String,
               let promptTitle = TaskTitleExtractor.extractFromPromptOnly(content, maxLength: 40) {
                return ResolvedConversationTitle(title: promptTitle, source: .prompt)
            }
        }

        return nil
    }

    private static func extractCodexMessageText(from rawContent: Any?) -> String? {
        if let text = rawContent as? String {
            return text
        }
        if let parts = rawContent as? [Any] {
            var chunks: [String] = []
            for part in parts {
                guard let dict = part as? [String: Any] else { continue }
                let partType = (dict["type"] as? String)?.lowercased()
                if partType == nil || partType == "input_text" || partType == "text" {
                    if let text = dict["text"] as? String, !text.isEmpty {
                        chunks.append(text)
                    }
                }
            }
            if !chunks.isEmpty {
                return chunks.joined(separator: "\n")
            }
        }
        return nil
    }

    // MARK: - Path Discovery Helpers

    public static func resolveCodexHomes(
        transcriptPath: String? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [URL] {
        var candidates: [URL] = []

        if let rawPath = transcriptPath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawPath.isEmpty {
            let expanded = expandTilde(rawPath, homeDirectory: homeDirectory)
            if let parent = parentDirectory(beforeComponentIn: ["sessions", "archived_sessions"], of: URL(fileURLWithPath: expanded)) {
                candidates.append(parent)
            }
        }

        if let rawEnv = environment["CODEX_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawEnv.isEmpty {
            let expanded = expandTilde(rawEnv, homeDirectory: homeDirectory)
            candidates.append(URL(fileURLWithPath: expanded, isDirectory: true))
        }

        candidates.append(homeDirectory.appendingPathComponent(".codex", isDirectory: true))
        return deduplicateDirectories(candidates)
    }

    public static func discoverCodexStateDatabases(
        codexHomes: [URL],
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [URL] {
        var candidateDirs: [URL] = []
        if let rawSQLiteHome = environment["CODEX_SQLITE_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawSQLiteHome.isEmpty {
            let expanded = expandTilde(rawSQLiteHome, homeDirectory: homeDirectory)
            candidateDirs.append(URL(fileURLWithPath: expanded, isDirectory: true))
        }
        candidateDirs.append(contentsOf: codexHomes)
        candidateDirs.append(homeDirectory.appendingPathComponent(".codex-sqlite", isDirectory: true))

        let uniqueDirs = deduplicateDirectories(candidateDirs)
        let fm = FileManager.default
        var results: [URL] = []
        var seenPaths = Set<String>()

        for dir in uniqueDirs {
            guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else {
                continue
            }

            var versioned: [(version: Int, url: URL)] = []
            var unversioned: URL?
            for name in names {
                if name == "state.sqlite" {
                    unversioned = dir.appendingPathComponent(name)
                } else if name.hasPrefix("state_"), name.hasSuffix(".sqlite") {
                    let start = name.index(name.startIndex, offsetBy: "state_".count)
                    let end = name.index(name.endIndex, offsetBy: -".sqlite".count)
                    let versionStr = String(name[start..<end])
                    if !versionStr.isEmpty,
                       versionStr.unicodeScalars.allSatisfy({ $0.value >= 0x30 && $0.value <= 0x39 }),
                       let version = Int(versionStr) {
                        versioned.append((version: version, url: dir.appendingPathComponent(name)))
                    }
                }
            }

            versioned.sort { $0.version > $1.version }
            for entry in versioned {
                let key = entry.url.standardizedFileURL.path
                if seenPaths.insert(key).inserted {
                    results.append(entry.url)
                }
            }
            if let unversioned {
                let key = unversioned.standardizedFileURL.path
                if seenPaths.insert(key).inserted {
                    results.append(unversioned)
                }
            }
        }

        return results
    }

    public static func resolveAntigravityDataDirs(
        transcriptPath: String? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [URL] {
        var candidates: [URL] = []

        if let rawPath = transcriptPath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawPath.isEmpty {
            let expanded = expandTilde(rawPath, homeDirectory: homeDirectory)
            if let parent = parentDirectory(beforeComponentIn: ["brain"], of: URL(fileURLWithPath: expanded)) {
                candidates.append(parent)
            }
        }

        if let rawEnv = environment["ANTIGRAVITY_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawEnv.isEmpty {
            let expanded = expandTilde(rawEnv, homeDirectory: homeDirectory)
            candidates.append(URL(fileURLWithPath: expanded, isDirectory: true))
        }

        let geminiDir = homeDirectory.appendingPathComponent(".gemini", isDirectory: true)
        candidates.append(geminiDir.appendingPathComponent("antigravity", isDirectory: true))
        candidates.append(geminiDir.appendingPathComponent("antigravity-ide", isDirectory: true))
        candidates.append(geminiDir.appendingPathComponent("antigravity-cli", isDirectory: true))

        return deduplicateDirectories(candidates)
    }

    public static func isSafeSinglePathComponent(_ id: String) -> Bool {
        guard !id.isEmpty, id != ".", id != ".." else {
            return false
        }
        return !id.contains("/") && !id.contains("\\") && !id.contains("\0")
    }

    private static func antigravityTranscriptCandidates(
        sessionId: String,
        transcriptPath: String?,
        dataDirs: [URL],
        homeDirectory: URL
    ) -> [URL] {
        var candidates: [URL] = []
        let fm = FileManager.default

        if let rawPath = transcriptPath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawPath.isEmpty {
            let expanded = expandTilde(rawPath, homeDirectory: homeDirectory)
            let url = URL(fileURLWithPath: expanded)
            if url.pathExtension.lowercased() == "jsonl" {
                let siblingFull = url.deletingLastPathComponent().appendingPathComponent("transcript_full.jsonl")
                candidates.append(siblingFull)
                candidates.append(url)
            } else {
                let logsDir = url
                    .appendingPathComponent(".system_generated", isDirectory: true)
                    .appendingPathComponent("logs", isDirectory: true)
                candidates.append(logsDir.appendingPathComponent("transcript_full.jsonl"))
                candidates.append(logsDir.appendingPathComponent("transcript.jsonl"))
            }
        }

        if isSafeSinglePathComponent(sessionId) {
            for dir in dataDirs {
                let logsDir = dir
                    .appendingPathComponent("brain", isDirectory: true)
                    .appendingPathComponent(sessionId, isDirectory: true)
                    .appendingPathComponent(".system_generated", isDirectory: true)
                    .appendingPathComponent("logs", isDirectory: true)
                candidates.append(logsDir.appendingPathComponent("transcript_full.jsonl"))
                candidates.append(logsDir.appendingPathComponent("transcript.jsonl"))
            }
        }

        var seen = Set<String>()
        var existing: [URL] = []
        for url in candidates {
            let key = url.standardizedFileURL.path
            if seen.insert(key).inserted && fm.fileExists(atPath: url.path) {
                existing.append(url)
            }
        }
        return existing
    }

    private static func parentDirectory(beforeComponentIn targets: Set<String>, of url: URL) -> URL? {
        let components = url.standardizedFileURL.pathComponents
        for idx in components.indices.reversed() where targets.contains(components[idx]) {
            guard idx > 0 else { continue }
            var dirURL = URL(fileURLWithPath: components[0], isDirectory: true)
            for part in components[1..<idx] {
                dirURL.appendPathComponent(part, isDirectory: true)
            }
            return dirURL
        }
        return nil
    }

    private static func deduplicateDirectories(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        var result: [URL] = []
        for url in urls {
            let key = url.standardizedFileURL.path
            if seen.insert(key).inserted {
                result.append(url)
            }
        }
        return result
    }

    private static func expandTilde(_ path: String, homeDirectory: URL) -> String {
        if path == "~" {
            return homeDirectory.path
        }
        if path.hasPrefix("~/") {
            let remainder = String(path.dropFirst(2))
            return homeDirectory.appendingPathComponent(remainder).path
        }
        return path
    }

    private static func readPrefix(of fileURL: URL, maxBytes: Int) -> Data? {
        guard maxBytes > 0, let handle = try? FileHandle(forReadingFrom: fileURL) else {
            return nil
        }
        defer {
            try? handle.close()
        }
        return try? handle.read(upToCount: maxBytes)
    }

    private static func firstNonEmptyString(in dict: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let str = dict[key] as? String {
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
            }
        }
        return nil
    }

    // MARK: - Read-Only SQLite Helpers

    #if canImport(SQLite3)
    private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private static let rawPromptPrefixes = [
        "<environment_context",
        "<permissions instructions",
        "<instructions",
        "<user_instructions",
        "<codex reminder",
        "<collaboration_mode",
        "<turn_aborted",
        "<user_request",
        "# AGENTS.md"
    ]

    private static func openReadOnlySQLite(at url: URL) -> OpaquePointer? {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(url.path, &db, flags, nil) == SQLITE_OK, let opened = db else {
            if let db {
                sqlite3_close(db)
            }
            return nil
        }
        sqlite3_busy_timeout(opened, 150)
        sqlite3_exec(opened, "PRAGMA query_only = ON;", nil, nil, nil)
        return opened
    }

    private static func columnString(_ stmt: OpaquePointer, index: Int32) -> String? {
        guard let cStr = sqlite3_column_text(stmt, index) else {
            return nil
        }
        let value = String(cString: cStr).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func looksLikeRawPrompt(_ title: String, firstUserMessage: String?) -> Bool {
        if title.count > 160 {
            return true
        }
        if let firstUserMessage,
           !firstUserMessage.isEmpty,
           title == firstUserMessage {
            return true
        }
        let lower = title.lowercased()
        return rawPromptPrefixes.contains { lower.hasPrefix($0.lowercased()) }
    }

    public static func queryCodexStateDatabase(at dbURL: URL, sessionId: String) -> ResolvedConversationTitle? {
        guard let db = openReadOnlySQLite(at: dbURL) else {
            return nil
        }
        defer { sqlite3_close(db) }

        var rawTitle: String?
        var rawFirstMsg: String?

        var stmt: OpaquePointer?
        let withFirstMsgSQL = "SELECT title, first_user_message FROM threads WHERE id = ? LIMIT 1;"
        if sqlite3_prepare_v2(db, withFirstMsgSQL, -1, &stmt, nil) == SQLITE_OK, let prepared = stmt {
            defer { sqlite3_finalize(prepared) }
            sqlite3_bind_text(prepared, 1, sessionId, -1, sqliteTransient)
            if sqlite3_step(prepared) == SQLITE_ROW {
                rawTitle = columnString(prepared, index: 0)
                rawFirstMsg = columnString(prepared, index: 1)
            }
        } else {
            if let stmt { sqlite3_finalize(stmt) }
            var fallbackStmt: OpaquePointer?
            let titleOnlySQL = "SELECT title FROM threads WHERE id = ? LIMIT 1;"
            if sqlite3_prepare_v2(db, titleOnlySQL, -1, &fallbackStmt, nil) == SQLITE_OK, let prepared = fallbackStmt {
                defer { sqlite3_finalize(prepared) }
                sqlite3_bind_text(prepared, 1, sessionId, -1, sqliteTransient)
                if sqlite3_step(prepared) == SQLITE_ROW {
                    rawTitle = columnString(prepared, index: 0)
                }
            } else if let fallbackStmt {
                sqlite3_finalize(fallbackStmt)
            }
        }

        if let rawTitle {
            if looksLikeRawPrompt(rawTitle, firstUserMessage: rawFirstMsg) {
                if let promptTitle = TaskTitleExtractor.extractFromPromptOnly(rawTitle, maxLength: 40) {
                    return ResolvedConversationTitle(title: promptTitle, source: .prompt)
                }
            } else if let cleaned = TaskTitleExtractor.cleanConversationTitle(rawTitle) {
                return ResolvedConversationTitle(title: cleaned, source: .canonical)
            }
        }

        if let rawFirstMsg,
           let promptTitle = TaskTitleExtractor.extractFromPromptOnly(rawFirstMsg, maxLength: 40) {
            return ResolvedConversationTitle(title: promptTitle, source: .prompt)
        }

        return nil
    }

    public static func queryAntigravitySummariesDatabase(at dbURL: URL, conversationId: String) -> String? {
        guard let db = openReadOnlySQLite(at: dbURL) else {
            return nil
        }
        defer { sqlite3_close(db) }

        let queries = [
            "SELECT title FROM conversation_summaries WHERE conversation_id = ? LIMIT 1;",
            "SELECT title FROM conversations_fts WHERE conversation_id = ? LIMIT 1;"
        ]
        for sql in queries {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let prepared = stmt {
                defer { sqlite3_finalize(prepared) }
                sqlite3_bind_text(prepared, 1, conversationId, -1, sqliteTransient)
                if sqlite3_step(prepared) == SQLITE_ROW,
                   let raw = columnString(prepared, index: 0),
                   let cleaned = TaskTitleExtractor.cleanConversationTitle(raw) {
                    return cleaned
                }
            } else if let stmt {
                sqlite3_finalize(stmt)
            }
        }

        return nil
    }

    public static func queryAntigravityRuntimeState(at dbURL: URL, conversationId: String) -> AntigravityRuntimeState? {
        guard let db = openReadOnlySQLite(at: dbURL) else {
            return nil
        }
        defer { sqlite3_close(db) }

        var stmt: OpaquePointer?
        let sql = "SELECT status, not_fully_idle, killed FROM conversation_summaries WHERE conversation_id = ? LIMIT 1;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let prepared = stmt else {
            if let stmt { sqlite3_finalize(stmt) }
            return nil
        }
        defer { sqlite3_finalize(prepared) }

        sqlite3_bind_text(prepared, 1, conversationId, -1, sqliteTransient)
        guard sqlite3_step(prepared) == SQLITE_ROW else {
            return nil
        }

        let statusText = columnString(prepared, index: 0)?.uppercased() ?? ""
        let notFullyIdle = sqlite3_column_int(prepared, 1)
        let killed = sqlite3_column_int(prepared, 2)

        if killed != 0 {
            return .idle
        }
        if statusText.contains("RUNNING") || notFullyIdle != 0 {
            return .running
        }
        if statusText == "CASCADE_RUN_STATUS_IDLE" && notFullyIdle == 0 {
            return .idle
        }
        return nil
    }
    #endif
}
