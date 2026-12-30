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
    case waiting
    case idle
}

public struct DiscoveredAntigravityThread: Sendable, Equatable {
    public let sessionId: String
    public let title: ResolvedConversationTitle?
    public let cwd: String?
    public let updatedAt: Date
    public let runtimeState: AntigravityRuntimeState
    public let isIgnored: Bool

    public init(
        sessionId: String,
        title: ResolvedConversationTitle? = nil,
        cwd: String? = nil,
        updatedAt: Date,
        runtimeState: AntigravityRuntimeState,
        isIgnored: Bool = false
    ) {
        self.sessionId = sessionId
        self.title = title
        self.cwd = cwd
        self.updatedAt = updatedAt
        self.runtimeState = runtimeState
        self.isIgnored = isIgnored
    }
}

public struct ResolvedConversationMetadata: Sendable, Equatable {
    public let title: ResolvedConversationTitle?
    public let antigravityRuntimeState: AntigravityRuntimeState?
    public let isIgnored: Bool

    public init(
        title: ResolvedConversationTitle? = nil,
        antigravityRuntimeState: AntigravityRuntimeState? = nil,
        isIgnored: Bool = false
    ) {
        self.title = title
        self.antigravityRuntimeState = antigravityRuntimeState
        self.isIgnored = isIgnored
    }
}

public enum CodexRuntimeState: String, Sendable, Equatable {
    case running
    case waiting
    case idle
}

public struct CodexRolloutStatus: Sendable, Equatable {
    public let state: CodexRuntimeState
    public let pendingCommand: String?
    public let modificationDate: Date?
    public let fileSize: UInt64

    public init(
        state: CodexRuntimeState,
        pendingCommand: String? = nil,
        modificationDate: Date? = nil,
        fileSize: UInt64 = 0
    ) {
        self.state = state
        self.pendingCommand = pendingCommand
        self.modificationDate = modificationDate
        self.fileSize = fileSize
    }
}

public struct DiscoveredCodexThread: Sendable, Equatable {
    public let sessionId: String
    public let title: ResolvedConversationTitle?
    public let cwd: String?
    public let rolloutPath: String?
    public let updatedAt: Date
    public let runtimeState: CodexRuntimeState
    public let pendingCommand: String?
    public let rolloutModificationDate: Date?
    public let rolloutFileSize: UInt64
    public let isSubagent: Bool

    public init(
        sessionId: String,
        title: ResolvedConversationTitle? = nil,
        cwd: String? = nil,
        rolloutPath: String? = nil,
        updatedAt: Date,
        runtimeState: CodexRuntimeState,
        pendingCommand: String? = nil,
        rolloutModificationDate: Date? = nil,
        rolloutFileSize: UInt64 = 0,
        isSubagent: Bool = false
    ) {
        self.sessionId = sessionId
        self.title = title
        self.cwd = cwd
        self.rolloutPath = rolloutPath
        self.updatedAt = updatedAt
        self.runtimeState = runtimeState
        self.pendingCommand = pendingCommand
        self.rolloutModificationDate = rolloutModificationDate
        self.rolloutFileSize = rolloutFileSize
        self.isSubagent = isSubagent
    }
}

public struct CodexStateDBThread: Sendable, Equatable {
    public let sessionId: String
    public let rolloutPath: String?
    public let cwd: String?
    public let updatedAt: Date
    public let source: String?
    public let threadSource: String?
    public let attachedThreadParentId: String?
    public let title: ResolvedConversationTitle?
    public let isSubagent: Bool
    public let isInternal: Bool
    public let isIgnored: Bool

    public init(
        sessionId: String,
        rolloutPath: String? = nil,
        cwd: String? = nil,
        updatedAt: Date,
        source: String? = nil,
        threadSource: String? = nil,
        attachedThreadParentId: String? = nil,
        title: ResolvedConversationTitle? = nil,
        isSubagent: Bool = false,
        isInternal: Bool = false,
        isIgnored: Bool = false
    ) {
        self.sessionId = sessionId
        self.rolloutPath = rolloutPath
        self.cwd = cwd
        self.updatedAt = updatedAt
        self.source = source
        self.threadSource = threadSource
        self.attachedThreadParentId = attachedThreadParentId
        self.title = title
        self.isSubagent = isSubagent
        self.isInternal = isInternal
        self.isIgnored = isIgnored
    }
}

public actor ConversationTitleResolver {
    private struct SessionIndexCacheEntry {
        let modificationDate: Date?
        let fileSize: UInt64
        let fileNumber: UInt64?
        let titles: [String: String]
    }

    private struct RolloutStatusCacheEntry {
        let modificationDate: Date?
        let fileSize: UInt64
        let fileNumber: UInt64?
        let status: CodexRolloutStatus?
    }

    private struct FileIgnoreCacheEntry {
        let modificationDate: Date?
        let fileSize: UInt64
        let fileNumber: UInt64?
        let isIgnored: Bool
    }

    private let homeDirectory: URL
    private let environment: [String: String]
    private var sessionIndexCache: [String: SessionIndexCacheEntry] = [:]
    private var rolloutStatusCache: [String: RolloutStatusCacheEntry] = [:]
    private var codexRolloutIgnoreCache: [String: FileIgnoreCacheEntry] = [:]
    private var antigravityTranscriptIgnoreCache: [String: FileIgnoreCacheEntry] = [:]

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
        if isSessionIgnored(request) {
            return ResolvedConversationMetadata(title: nil, antigravityRuntimeState: nil, isIgnored: true)
        }
        let title = resolve(request)
        if BrownieIgnoreTag.matches(title?.title, stripBootstrap: false) {
            return ResolvedConversationMetadata(title: nil, antigravityRuntimeState: nil, isIgnored: true)
        }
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
        return ResolvedConversationMetadata(title: title, antigravityRuntimeState: runtimeState, isIgnored: false)
    }

    public func resolveMetadataBatch(_ requests: [TitleLookupRequest]) -> [String: ResolvedConversationMetadata] {
        var results: [String: ResolvedConversationMetadata] = [:]
        results.reserveCapacity(requests.count)
        for request in requests {
            let meta = resolveMetadata(request)
            if meta.title != nil || meta.antigravityRuntimeState != nil || meta.isIgnored {
                results[request.sessionId] = meta
            }
        }
        return results
    }

    private func isSessionIgnored(_ request: TitleLookupRequest) -> Bool {
        let fm = FileManager.default
        switch request.source {
        case .codex:
            let codexHomes = Self.resolveCodexHomes(
                transcriptPath: request.transcriptPath,
                environment: environment,
                homeDirectory: homeDirectory
            )
            for home in codexHomes {
                let indexURL = home.appendingPathComponent("session_index.jsonl")
                if let indexMap = loadCodexSessionIndex(at: indexURL),
                   let name = indexMap[request.sessionId],
                   BrownieIgnoreTag.matches(name, stripBootstrap: false) {
                    return true
                }
            }
            #if canImport(SQLite3)
            let dbURLs = Self.discoverCodexStateDatabases(
                codexHomes: codexHomes,
                environment: environment,
                homeDirectory: homeDirectory
            )
            for dbURL in dbURLs {
                if let info = Self.queryCodexStateDatabaseIgnoreInfo(at: dbURL, sessionId: request.sessionId) {
                    if info.isIgnored {
                        return true
                    }
                    if let rawPath = info.rolloutPath?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !rawPath.isEmpty {
                        let rolloutURL = Self.resolveRolloutURL(
                            rawPath,
                            codexHomes: codexHomes,
                            homeDirectory: homeDirectory
                        )
                        if fm.fileExists(atPath: rolloutURL.path),
                           cachedCodexRolloutIgnored(at: rolloutURL) {
                            return true
                        }
                    }
                }
            }
            #endif
            if let rawTranscript = request.transcriptPath?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawTranscript.isEmpty {
                let expanded = Self.expandTilde(rawTranscript, homeDirectory: homeDirectory)
                let rolloutURL = URL(fileURLWithPath: expanded)
                if fm.fileExists(atPath: rolloutURL.path),
                   (cachedCodexRolloutIgnored(at: rolloutURL) || Self.isCodexInternalRollout(at: rolloutURL)) {
                    return true
                }
            }
            return false

        case .antigravity:
            let dataDirs = Self.resolveAntigravityDataDirs(
                transcriptPath: request.transcriptPath,
                environment: environment,
                homeDirectory: homeDirectory
            )
            if Self.isSafeSinglePathComponent(request.sessionId) {
                for dir in dataDirs {
                    let pbtxtURL = dir
                        .appendingPathComponent("annotations", isDirectory: true)
                        .appendingPathComponent("\(request.sessionId).pbtxt")
                    if let data = try? Data(contentsOf: pbtxtURL),
                       let content = String(data: data, encoding: .utf8),
                       let pbtxtTitle = Self.parsePbtxtTitle(from: content),
                       BrownieIgnoreTag.matches(pbtxtTitle, stripBootstrap: false) {
                        return true
                    }
                }
            }
            #if canImport(SQLite3)
            for dir in dataDirs {
                let dbURL = dir.appendingPathComponent("conversation_summaries.db")
                if Self.queryAntigravitySummariesDatabaseIsIgnored(at: dbURL, conversationId: request.sessionId) {
                    return true
                }
            }
            #endif
            for candidateURL in Self.antigravityTranscriptCandidates(
                sessionId: request.sessionId,
                transcriptPath: request.transcriptPath,
                dataDirs: dataDirs,
                homeDirectory: homeDirectory
            ) {
                if cachedAntigravityTranscriptIgnored(at: candidateURL) {
                    return true
                }
            }
            return false
        }
    }

    public func discoverActiveAntigravityThreads(
        now: Date = Date(),
        trackedSessionIds: Set<String> = [],
        maxDiscoveryAge: TimeInterval = 7200,
        limit: Int = 30
    ) -> [DiscoveredAntigravityThread] {
        #if canImport(SQLite3)
        let dataDirs = Self.resolveAntigravityDataDirs(
            environment: environment,
            homeDirectory: homeDirectory
        )

        var bestById: [String: (thread: DiscoveredAntigravityThread, dataDir: URL)] = [:]
        var ignoredIds = Set<String>()

        func stateRank(_ state: AntigravityRuntimeState) -> Int {
            switch state {
            case .waiting: return 3
            case .running: return 2
            case .idle: return 1
            }
        }

        for dir in dataDirs {
            let dbURL = dir.appendingPathComponent("conversation_summaries.db")
            guard FileManager.default.fileExists(atPath: dbURL.path) else {
                continue
            }
            let threads = Self.queryRecentAntigravityThreads(
                at: dbURL,
                trackedSessionIds: trackedSessionIds,
                limit: limit
            )
            for thread in threads {
                if thread.isIgnored {
                    ignoredIds.insert(thread.sessionId)
                    bestById.removeValue(forKey: thread.sessionId)
                    continue
                }
                if ignoredIds.contains(thread.sessionId) {
                    continue
                }
                if let existing = bestById[thread.sessionId] {
                    let newRank = stateRank(thread.runtimeState)
                    let oldRank = stateRank(existing.thread.runtimeState)
                    if newRank > oldRank || (newRank == oldRank && thread.updatedAt > existing.thread.updatedAt) {
                        bestById[thread.sessionId] = (thread, dir)
                    }
                } else {
                    bestById[thread.sessionId] = (thread, dir)
                }
            }
        }

        var results: [DiscoveredAntigravityThread] = []
        results.reserveCapacity(bestById.count)

        for entry in bestById.values {
            var thread = entry.thread
            let isTracked = trackedSessionIds.contains(thread.sessionId)
            if !isTracked && thread.updatedAt != .distantPast && now.timeIntervalSince(thread.updatedAt) > maxDiscoveryAge {
                continue
            }
            if thread.runtimeState == .idle && !isTracked {
                continue
            }
            if BrownieIgnoreTag.matches(thread.title?.title, stripBootstrap: false) {
                continue
            }

            if Self.isSafeSinglePathComponent(thread.sessionId) {
                let pbtxtURL = entry.dataDir
                    .appendingPathComponent("annotations", isDirectory: true)
                    .appendingPathComponent("\(thread.sessionId).pbtxt")
                if let data = try? Data(contentsOf: pbtxtURL),
                   let content = String(data: data, encoding: .utf8),
                   let pbtxtTitle = Self.parsePbtxtTitle(from: content) {
                    if BrownieIgnoreTag.matches(pbtxtTitle, stripBootstrap: false) {
                        continue
                    }
                    thread = DiscoveredAntigravityThread(
                        sessionId: thread.sessionId,
                        title: ResolvedConversationTitle(title: pbtxtTitle, source: .canonical),
                        cwd: thread.cwd,
                        updatedAt: thread.updatedAt,
                        runtimeState: thread.runtimeState
                    )
                }
            }

            let transcriptCandidates = Self.antigravityTranscriptCandidates(
                sessionId: thread.sessionId,
                transcriptPath: nil,
                dataDirs: [entry.dataDir],
                homeDirectory: homeDirectory
            )
            if transcriptCandidates.contains(where: { cachedAntigravityTranscriptIgnored(at: $0) }) {
                continue
            }

            results.append(thread)
        }

        results.sort { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            return lhs.sessionId < rhs.sessionId
        }
        return results
        #else
        return []
        #endif
    }

    public func discoverActiveCodexThreads(
        now: Date = Date(),
        trackedSessionIds: Set<String> = [],
        maxDiscoveryAge: TimeInterval = 7200,
        limit: Int = 30
    ) -> [DiscoveredCodexThread] {
        let codexHomes = Self.resolveCodexHomes(
            environment: environment,
            homeDirectory: homeDirectory
        )

        var sessionIndexTitles: [String: String] = [:]
        for home in codexHomes {
            let indexURL = home.appendingPathComponent("session_index.jsonl")
            if let indexMap = loadCodexSessionIndex(at: indexURL) {
                for (id, name) in indexMap where sessionIndexTitles[id] == nil {
                    sessionIndexTitles[id] = name
                }
            }
        }

        struct Candidate {
            let sessionId: String
            let rolloutURL: URL
            let cwd: String?
            let dbTitle: ResolvedConversationTitle?
            let dbUpdatedAt: Date
            let isSubagent: Bool
        }

        let fm = FileManager.default
        var candidatesById: [String: Candidate] = [:]
        var skippedSubagentIds = Set<String>()
        var knownRolloutPaths = Set<String>()

        #if canImport(SQLite3)
        let dbURLs = Self.discoverCodexStateDatabases(
            codexHomes: codexHomes,
            environment: environment,
            homeDirectory: homeDirectory
        )
        if let newestDB = dbURLs.first {
            let dbThreads = Self.queryRecentCodexThreads(
                at: newestDB,
                trackedSessionIds: trackedSessionIds,
                limit: limit
            )
            for thread in dbThreads {
                if thread.isSubagent || thread.isInternal || thread.isIgnored {
                    skippedSubagentIds.insert(thread.sessionId)
                    if let rawPath = thread.rolloutPath?.trimmingCharacters(in: .whitespacesAndNewlines), !rawPath.isEmpty {
                        let resolvedURL = Self.resolveRolloutURL(rawPath, codexHomes: codexHomes, homeDirectory: homeDirectory)
                        knownRolloutPaths.insert(resolvedURL.standardizedFileURL.path)
                    }
                    continue
                }
                guard let rawPath = thread.rolloutPath?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !rawPath.isEmpty else {
                    continue
                }
                let rolloutURL = Self.resolveRolloutURL(rawPath, codexHomes: codexHomes, homeDirectory: homeDirectory)
                knownRolloutPaths.insert(rolloutURL.standardizedFileURL.path)
                guard fm.fileExists(atPath: rolloutURL.path) else {
                    continue
                }
                if candidatesById[thread.sessionId] == nil {
                    candidatesById[thread.sessionId] = Candidate(
                        sessionId: thread.sessionId,
                        rolloutURL: rolloutURL,
                        cwd: thread.cwd,
                        dbTitle: thread.title,
                        dbUpdatedAt: thread.updatedAt,
                        isSubagent: false
                    )
                }
            }
        }
        #endif

        let recentRollouts = Self.scanRecentCodexRolloutFiles(
            codexHomes: codexHomes,
            now: now,
            trackedSessionIds: trackedSessionIds,
            maxDiscoveryAge: maxDiscoveryAge
        )
        for (rolloutURL, modDate) in recentRollouts {
            let stdPath = rolloutURL.standardizedFileURL.path
            if knownRolloutPaths.contains(stdPath) {
                continue
            }
            let meta = Self.parseCodexRolloutMeta(from: rolloutURL)
            guard let sessionId = meta.sessionId, !sessionId.isEmpty else {
                continue
            }
            if skippedSubagentIds.contains(sessionId) || meta.isSubagent || meta.isInternal || meta.isIgnored {
                skippedSubagentIds.insert(sessionId)
                knownRolloutPaths.insert(stdPath)
                continue
            }
            knownRolloutPaths.insert(stdPath)
            if candidatesById[sessionId] == nil {
                candidatesById[sessionId] = Candidate(
                    sessionId: sessionId,
                    rolloutURL: rolloutURL,
                    cwd: meta.cwd,
                    dbTitle: nil,
                    dbUpdatedAt: modDate,
                    isSubagent: false
                )
            }
        }

        var discovered: [DiscoveredCodexThread] = []
        discovered.reserveCapacity(candidatesById.count)

        for candidate in candidatesById.values where !candidate.isSubagent {
            let isTracked = trackedSessionIds.contains(candidate.sessionId)
            guard let rolloutStatus = cachedCodexRolloutStatus(at: candidate.rolloutURL) else {
                continue
            }

            let effectiveUpdatedAt = max(candidate.dbUpdatedAt, rolloutStatus.modificationDate ?? .distantPast)
            if !isTracked && now.timeIntervalSince(effectiveUpdatedAt) > maxDiscoveryAge {
                continue
            }
            if rolloutStatus.state == .idle && !isTracked {
                continue
            }
            if cachedCodexRolloutIgnored(at: candidate.rolloutURL) {
                continue
            }

            let resolvedTitle: ResolvedConversationTitle?
            if let indexed = sessionIndexTitles[candidate.sessionId] {
                resolvedTitle = ResolvedConversationTitle(title: indexed, source: .canonical)
            } else if let dbTitle = candidate.dbTitle {
                resolvedTitle = dbTitle
            } else {
                resolvedTitle = Self.parseCodexRolloutTitle(from: candidate.rolloutURL)
            }

            if BrownieIgnoreTag.matches(resolvedTitle?.title, stripBootstrap: false)
                || Self.isCodexInternalMemoryCwd(candidate.cwd, environment: environment)
                || Self.isCodexInternalPrompt(resolvedTitle?.title)
                || (resolvedTitle == nil && Self.isCodexInternalRollout(at: candidate.rolloutURL)) {
                continue
            }

            discovered.append(
                DiscoveredCodexThread(
                    sessionId: candidate.sessionId,
                    title: resolvedTitle,
                    cwd: candidate.cwd,
                    rolloutPath: candidate.rolloutURL.path,
                    updatedAt: effectiveUpdatedAt,
                    runtimeState: rolloutStatus.state,
                    pendingCommand: rolloutStatus.pendingCommand,
                    rolloutModificationDate: rolloutStatus.modificationDate,
                    rolloutFileSize: rolloutStatus.fileSize,
                    isSubagent: false
                )
            )
        }

        discovered.sort { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            return lhs.sessionId < rhs.sessionId
        }
        return discovered
    }

    private func cachedCodexRolloutStatus(at fileURL: URL) -> CodexRolloutStatus? {
        let path = fileURL.path
        let fm = FileManager.default
        guard fm.fileExists(atPath: path),
              let attrs = try? fm.attributesOfItem(atPath: path) else {
            rolloutStatusCache.removeValue(forKey: path)
            return nil
        }

        let modDate = attrs[.modificationDate] as? Date
        let fileSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let fileNumber = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value

        if let cached = rolloutStatusCache[path],
           cached.modificationDate == modDate,
           cached.fileSize == fileSize,
           cached.fileNumber == fileNumber {
            return cached.status
        }

        let computed = Self.inspectCodexRolloutStatus(at: fileURL, modificationDate: modDate, fileSize: fileSize)
        rolloutStatusCache[path] = RolloutStatusCacheEntry(
            modificationDate: modDate,
            fileSize: fileSize,
            fileNumber: fileNumber,
            status: computed
        )
        return computed
    }

    private func cachedCodexRolloutIgnored(at fileURL: URL) -> Bool {
        let path = fileURL.path
        let fm = FileManager.default
        guard fm.fileExists(atPath: path),
              let attrs = try? fm.attributesOfItem(atPath: path) else {
            codexRolloutIgnoreCache.removeValue(forKey: path)
            return false
        }

        let modDate = attrs[.modificationDate] as? Date
        let fileSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let fileNumber = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value

        if let cached = codexRolloutIgnoreCache[path],
           cached.modificationDate == modDate,
           cached.fileSize == fileSize,
           cached.fileNumber == fileNumber {
            return cached.isIgnored
        }

        let computed = Self.isCodexIgnoredRollout(at: fileURL)
        codexRolloutIgnoreCache[path] = FileIgnoreCacheEntry(
            modificationDate: modDate,
            fileSize: fileSize,
            fileNumber: fileNumber,
            isIgnored: computed
        )
        return computed
    }

    private func cachedAntigravityTranscriptIgnored(at fileURL: URL) -> Bool {
        let path = fileURL.path
        let fm = FileManager.default
        guard fm.fileExists(atPath: path),
              let attrs = try? fm.attributesOfItem(atPath: path) else {
            antigravityTranscriptIgnoreCache.removeValue(forKey: path)
            return false
        }

        let modDate = attrs[.modificationDate] as? Date
        let fileSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let fileNumber = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value

        if let cached = antigravityTranscriptIgnoreCache[path],
           cached.modificationDate == modDate,
           cached.fileSize == fileSize,
           cached.fileNumber == fileNumber {
            return cached.isIgnored
        }

        let computed = Self.isAntigravityIgnoredTranscriptFile(at: fileURL)
        antigravityTranscriptIgnoreCache[path] = FileIgnoreCacheEntry(
            modificationDate: modDate,
            fileSize: fileSize,
            fileNumber: fileNumber,
            isIgnored: computed
        )
        return computed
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

    // MARK: - Codex Live Rollout Inspection (Cross-Platform)

    private static let codexTailInitialBytes = 262_144
    private static let codexTailRetryBytes = 1_048_576

    private static let codexTerminalEventTypes: Set<String> = [
        "task_complete",
        "turn_complete",
        "turn_aborted",
        "shutdown_complete",
        "session_end"
    ]

    private static let codexTerminalTopTypes: Set<String> = [
        "task_complete",
        "turn_complete",
        "turn_aborted"
    ]

    private static let codexWaitingEventTypes: Set<String> = [
        "exec_approval_request",
        "apply_patch_approval_request",
        "request_user_input",
        "elicitation_request"
    ]

    private static let codexRunningEventTypes: Set<String> = [
        "task_started",
        "turn_started",
        "user_message",
        "agent_reasoning",
        "agent_reasoning_delta",
        "agent_reasoning_section_break",
        "agent_message",
        "exec_command_begin",
        "exec_command_end",
        "exec_command_output_delta",
        "mcp_tool_call_begin",
        "mcp_tool_call_end",
        "patch_apply_begin",
        "patch_apply_end",
        "web_search_begin",
        "web_search_end",
        "item_started",
        "item_completed",
        "raw_response_completed",
        "collab_agent_spawn_begin",
        "collab_agent_spawn_end",
        "collab_waiting_begin",
        "collab_waiting_end"
    ]

    private static let codexRunningResponseItemTypes: Set<String> = [
        "function_call",
        "function_call_output",
        "custom_tool_call",
        "custom_tool_call_output",
        "local_shell_call",
        "web_search_call",
        "mcp_tool_call",
        "reasoning"
    ]

    public static func isCodexSubagent(
        source: String?,
        threadSource: String? = nil,
        attachedThreadParentId: String? = nil
    ) -> Bool {
        if let parent = attachedThreadParentId?.trimmingCharacters(in: .whitespacesAndNewlines),
           !parent.isEmpty {
            return true
        }
        if let source, source.lowercased().contains("subagent") {
            return true
        }
        if let threadSource, threadSource.lowercased().contains("subagent") {
            return true
        }
        return false
    }

    public static func isCodexInternalSource(
        source: String?,
        threadSource: String? = nil
    ) -> Bool {
        let markers = [
            "\"internal\"",
            "memory_consolidation",
            "memoryconsolidation",
            "memory-consolidation",
            "memory_writing",
            "memorywriting",
            "memory-writing"
        ]
        for candidate in [source, threadSource] {
            guard let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !trimmed.isEmpty else {
                continue
            }
            let lower = trimmed.lowercased()
            if lower == "internal" || markers.contains(where: { lower.contains($0) }) {
                return true
            }
        }
        return false
    }

    public static func isCodexInternalMemoryCwd(
        _ cwd: String?,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        guard let raw = cwd?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return false
        }
        let expanded = (raw as NSString).expandingTildeInPath
        let cwdComponents = URL(fileURLWithPath: expanded).standardizedFileURL.pathComponents

        func isMemoryDirectoryName(_ component: String) -> Bool {
            let lower = component.lowercased()
            return lower == "memories" || lower.hasPrefix("memories_")
        }

        if cwdComponents.count >= 2 {
            for index in 0..<(cwdComponents.count - 1) {
                if cwdComponents[index].lowercased() == ".codex",
                   isMemoryDirectoryName(cwdComponents[index + 1]) {
                    return true
                }
            }
        }

        if let rawCodexHome = environment["CODEX_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawCodexHome.isEmpty {
            let expandedHome = (rawCodexHome as NSString).expandingTildeInPath
            let homeComponents = URL(fileURLWithPath: expandedHome).standardizedFileURL.pathComponents
            if cwdComponents.count > homeComponents.count,
               Array(cwdComponents.prefix(homeComponents.count)) == homeComponents,
               isMemoryDirectoryName(cwdComponents[homeComponents.count]) {
                return true
            }
        }

        return false
    }

    public static func isCodexInternalPrompt(_ text: String?) -> Bool {
        guard let text else { return false }
        let quoteChars = CharacterSet(charactersIn: "\"'“”`")
        let trimmed = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: quoteChars)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        var headingStripped = trimmed
        while headingStripped.hasPrefix("#") {
            headingStripped.removeFirst()
        }
        let cleaned = headingStripped
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: quoteChars)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return false }

        let normalized = cleaned
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .lowercased()

        if normalized.hasPrefix("this is an app-generated request") {
            return true
        }
        if normalized.contains("this is an app-generated request for a")
            && normalized.contains("the user did not write") {
            return true
        }
        if normalized.hasPrefix("consolidate the supplied rollout summari") {
            return true
        }
        if normalized.hasPrefix("consolidate the following rollout summaries into memory_summary.md") {
            return true
        }
        if normalized.contains("consolidate the supplied rollout summaries into memory_summary.md") {
            return true
        }
        if normalized.contains("consolidate the following rollout summaries into memory_summary.md") {
            return true
        }
        if normalized.hasPrefix("memory writing agent:") {
            return true
        }
        if normalized.contains("memory writing agent: phase ") {
            return true
        }
        if normalized.hasPrefix("you are a memory writing agent") {
            return true
        }
        if normalized.contains("you are a memory writing agent. your job:") {
            return true
        }
        var withoutEllipsis = normalized
        while true {
            if withoutEllipsis.hasSuffix("…") {
                withoutEllipsis.removeLast()
            } else if withoutEllipsis.hasSuffix("...") {
                withoutEllipsis.removeLast(3)
            } else {
                break
            }
            withoutEllipsis = withoutEllipsis.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if withoutEllipsis == "memory writing agent" {
            return true
        }
        return false
    }

    public static func isCodexInternalRollout(
        at fileURL: URL,
        maxBytes: Int = 131_072
    ) -> Bool {
        guard let prefixData = readPrefix(of: fileURL, maxBytes: maxBytes) else {
            return false
        }
        let text = String(decoding: prefixData, as: UTF8.self)
        var checkedFirstUserMessage = false
        for rawLine in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty,
                  let lineData = line.data(using: .utf8),
                  let json = (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any],
                  let entryType = json["type"] as? String,
                  let payload = json["payload"] as? [String: Any] else {
                continue
            }

            if entryType == "session_meta" {
                if let sourceDict = payload["source"] as? [String: Any],
                   (sourceDict["internal"] != nil || sourceDict["subagent"] != nil) {
                    return true
                }
                let sourceStr = payload["source"] as? String
                let threadSourceStr = payload["thread_source"] as? String
                if isCodexInternalSource(source: sourceStr, threadSource: threadSourceStr) {
                    return true
                }
                let cwd = firstNonEmptyString(in: payload, keys: ["cwd", "working_directory"])
                if isCodexInternalMemoryCwd(cwd) {
                    return true
                }
                if let rawName = firstNonEmptyString(in: payload, keys: ["thread_name", "title"]),
                   isCodexInternalPrompt(rawName) {
                    return true
                }
            } else if entryType == "event_msg",
                      (payload["type"] as? String) == "user_message",
                      !checkedFirstUserMessage,
                      let message = payload["message"] as? String {
                if isCodexInternalPrompt(message) {
                    return true
                }
                if !TaskTitleExtractor.stripBootstrapNoise(from: message).isEmpty {
                    checkedFirstUserMessage = true
                }
            } else if entryType == "response_item",
                      (payload["type"] as? String) == "message" {
                let role = (payload["role"] as? String)?.lowercased()
                if role == "developer" || role == "system" {
                    if let messageText = extractCodexMessageText(from: payload["content"]),
                       isCodexInternalPrompt(messageText) {
                        return true
                    }
                } else if role == "user",
                          !checkedFirstUserMessage,
                          let messageText = extractCodexMessageText(from: payload["content"]) {
                    if isCodexInternalPrompt(messageText) {
                        return true
                    }
                    if !TaskTitleExtractor.stripBootstrapNoise(from: messageText).isEmpty {
                        checkedFirstUserMessage = true
                    }
                }
            }
        }
        return false
    }

    public static func isCodexIgnoredRollout(
        at fileURL: URL,
        maxBytes: Int = 131_072
    ) -> Bool {
        if let prefixData = readPrefix(of: fileURL, maxBytes: maxBytes),
           codexRolloutDataContainsIgnoreTag(prefixData, startsMidLine: false) {
            return true
        }
        if let tail = readTail(of: fileURL, maxBytes: maxBytes),
           tail.fileSize > UInt64(maxBytes),
           codexRolloutDataContainsIgnoreTag(tail.data, startsMidLine: tail.startsMidLine) {
            return true
        }
        return false
    }

    private static func codexRolloutDataContainsIgnoreTag(
        _ data: Data,
        startsMidLine: Bool
    ) -> Bool {
        guard !data.isEmpty else {
            return false
        }

        let slice: Data
        if startsMidLine {
            guard let newlineIndex = data.firstIndex(of: 0x0A) else {
                return false
            }
            let afterNewline = data.index(after: newlineIndex)
            slice = data[afterNewline...]
        } else {
            slice = data
        }

        let text = String(decoding: slice, as: UTF8.self)
        guard BrownieIgnoreTag.matches(text, stripBootstrap: false) else {
            return false
        }

        for rawLine in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty,
                  let lineData = line.data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any],
                  let entryType = obj["type"] as? String,
                  let payload = obj["payload"] as? [String: Any] else {
                continue
            }

            if entryType == "session_meta" {
                if let rawName = firstNonEmptyString(in: payload, keys: ["thread_name", "title"]),
                   BrownieIgnoreTag.matches(rawName, stripBootstrap: false) {
                    return true
                }
            } else if entryType == "event_msg",
                      (payload["type"] as? String) == "user_message",
                      let message = payload["message"] as? String,
                      BrownieIgnoreTag.matches(message, stripBootstrap: true) {
                return true
            } else if entryType == "response_item",
                      (payload["type"] as? String) == "message",
                      (payload["role"] as? String)?.lowercased() == "user",
                      codexMessageContentContainsIgnoreTag(payload["content"]) {
                return true
            }
        }
        return false
    }

    private static func codexMessageContentContainsIgnoreTag(_ rawContent: Any?) -> Bool {
        if let text = rawContent as? String {
            return BrownieIgnoreTag.matches(text, stripBootstrap: true)
        }
        if let parts = rawContent as? [Any] {
            for part in parts {
                guard let dict = part as? [String: Any] else { continue }
                let partType = (dict["type"] as? String)?.lowercased()
                if partType == nil || partType == "input_text" || partType == "text" {
                    if let text = dict["text"] as? String,
                       BrownieIgnoreTag.matches(text, stripBootstrap: true) {
                        return true
                    }
                }
            }
        }
        return false
    }

    public static func isAntigravityIgnoredTranscriptFile(
        at fileURL: URL,
        maxBytes: Int = 131_072
    ) -> Bool {
        if let prefixData = readPrefix(of: fileURL, maxBytes: maxBytes),
           antigravityTranscriptDataContainsIgnoreTag(prefixData, startsMidLine: false) {
            return true
        }
        if let tail = readTail(of: fileURL, maxBytes: maxBytes),
           tail.fileSize > UInt64(maxBytes),
           antigravityTranscriptDataContainsIgnoreTag(tail.data, startsMidLine: tail.startsMidLine) {
            return true
        }
        return false
    }

    private static func antigravityTranscriptDataContainsIgnoreTag(
        _ data: Data,
        startsMidLine: Bool
    ) -> Bool {
        guard !data.isEmpty else {
            return false
        }

        let slice: Data
        if startsMidLine {
            guard let newlineIndex = data.firstIndex(of: 0x0A) else {
                return false
            }
            let afterNewline = data.index(after: newlineIndex)
            slice = data[afterNewline...]
        } else {
            slice = data
        }

        let text = String(decoding: slice, as: UTF8.self)
        guard BrownieIgnoreTag.matches(text, stripBootstrap: false) else {
            return false
        }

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
               BrownieIgnoreTag.matches(content, stripBootstrap: true) {
                return true
            }
            if let fallback = firstNonEmptyString(in: json, keys: ["text", "message", "prompt"]),
               BrownieIgnoreTag.matches(fallback, stripBootstrap: true) {
                return true
            }
        }
        return false
    }

    public static func isAntigravityIgnoredTranscript(transcriptPath: String) -> Bool {
        let trimmed = transcriptPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return false
        }
        let expanded = expandTilde(trimmed, homeDirectory: FileManager.default.homeDirectoryForCurrentUser)
        let url = URL(fileURLWithPath: expanded)
        var candidates: [URL] = []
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

        let fm = FileManager.default
        var seen = Set<String>()
        for candidate in candidates {
            let key = candidate.standardizedFileURL.path
            if seen.insert(key).inserted && fm.fileExists(atPath: candidate.path) {
                if isAntigravityIgnoredTranscriptFile(at: candidate) {
                    return true
                }
            }
        }
        return false
    }

    public static func inspectCodexRolloutStatus(at fileURL: URL) -> CodexRolloutStatus? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let modDate = attrs?[.modificationDate] as? Date
        let fileSize = (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
        return inspectCodexRolloutStatus(at: fileURL, modificationDate: modDate, fileSize: fileSize)
    }

    private static func inspectCodexRolloutStatus(
        at fileURL: URL,
        modificationDate: Date?,
        fileSize: UInt64
    ) -> CodexRolloutStatus? {
        guard let initialTail = readTail(of: fileURL, maxBytes: codexTailInitialBytes) else {
            return nil
        }

        let initialParsed = parseCodexRolloutStatusDetailed(
            fromTailData: initialTail.data,
            startsMidLine: initialTail.startsMidLine
        )
        if let result = initialParsed.status {
            return CodexRolloutStatus(
                state: result.state,
                pendingCommand: result.pendingCommand,
                modificationDate: modificationDate,
                fileSize: max(fileSize, initialTail.fileSize)
            )
        }

        if initialTail.fileSize > UInt64(codexTailInitialBytes) && initialParsed.validJSONCount == 0 {
            guard let retryTail = readTail(of: fileURL, maxBytes: codexTailRetryBytes) else {
                return nil
            }
            if let retryResult = parseCodexRolloutStatus(
                fromTailData: retryTail.data,
                startsMidLine: retryTail.startsMidLine
            ) {
                return CodexRolloutStatus(
                    state: retryResult.state,
                    pendingCommand: retryResult.pendingCommand,
                    modificationDate: modificationDate,
                    fileSize: max(fileSize, retryTail.fileSize)
                )
            }
        }

        return nil
    }

    public static func parseCodexRolloutStatus(
        fromTailData data: Data,
        startsMidLine: Bool
    ) -> (state: CodexRuntimeState, pendingCommand: String?)? {
        parseCodexRolloutStatusDetailed(fromTailData: data, startsMidLine: startsMidLine).status
    }

    private static func parseCodexRolloutStatusDetailed(
        fromTailData data: Data,
        startsMidLine: Bool
    ) -> (status: (state: CodexRuntimeState, pendingCommand: String?)?, validJSONCount: Int) {
        guard !data.isEmpty else {
            return (nil, 0)
        }

        let slice: Data
        if startsMidLine {
            guard let newlineIndex = data.firstIndex(of: 0x0A) else {
                return (nil, 0)
            }
            let afterNewline = data.index(after: newlineIndex)
            slice = data[afterNewline...]
        } else {
            slice = data
        }

        let text = String(decoding: slice, as: UTF8.self)
        let lines = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" })
        var validJSONCount = 0

        for rawLine in lines.reversed() {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty,
                  let lineData = line.data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any] else {
                continue
            }
            validJSONCount += 1

            let topType = (obj["type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let payload = obj["payload"] as? [String: Any]
            let payloadType = (payload?["type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

            if topType == "event_msg", let payloadType, codexTerminalEventTypes.contains(payloadType) {
                return ((.idle, nil), validJSONCount)
            }
            if let topType, codexTerminalTopTypes.contains(topType) {
                return ((.idle, nil), validJSONCount)
            }

            if topType == "event_msg", let payloadType, codexWaitingEventTypes.contains(payloadType) {
                let pending = payload.flatMap { extractCodexPendingCommand(from: $0) }
                return ((.waiting, pending), validJSONCount)
            }

            if topType == "event_msg", let payloadType, codexRunningEventTypes.contains(payloadType) {
                return ((.running, nil), validJSONCount)
            }

            if topType == "response_item", let payloadType {
                if codexRunningResponseItemTypes.contains(payloadType) {
                    return ((.running, nil), validJSONCount)
                }
                if payloadType == "message" {
                    let role = (payload?["role"] as? String)?.lowercased()
                    if role == "assistant" {
                        return ((.running, nil), validJSONCount)
                    }
                    if role == "user",
                       let content = extractCodexMessageText(from: payload?["content"]),
                       TaskTitleExtractor.extractFromPromptOnly(content, maxLength: 40) != nil {
                        return ((.running, nil), validJSONCount)
                    }
                }
            }
        }

        return (nil, validJSONCount)
    }

    private static func extractCodexPendingCommand(from payload: [String: Any]) -> String? {
        for key in ["command", "cmd"] {
            if let str = payload[key] as? String {
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
            } else if let parts = payload[key] as? [Any] {
                let joined = parts.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                if !joined.isEmpty {
                    return joined
                }
            }
        }
        return firstNonEmptyString(in: payload, keys: ["question", "reason", "message", "prompt"])
    }

    private static func parseCodexRolloutMeta(from fileURL: URL) -> (sessionId: String?, cwd: String?, isSubagent: Bool, isInternal: Bool, isIgnored: Bool) {
        var sessionId: String?
        var cwd: String?
        var isSubagent = false
        var isInternal = false
        var isIgnored = false

        if let prefixData = readPrefix(of: fileURL, maxBytes: 131_072) {
            let text = String(decoding: prefixData, as: UTF8.self)
            var didParseSessionMeta = false
            var checkedFirstUserMessageForInternal = false
            for rawLine in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                guard !line.isEmpty,
                      let lineData = line.data(using: .utf8),
                      let obj = (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any],
                      let entryType = obj["type"] as? String,
                      let payload = obj["payload"] as? [String: Any] else {
                    continue
                }
                if entryType == "session_meta", !didParseSessionMeta {
                    didParseSessionMeta = true
                    sessionId = firstNonEmptyString(in: payload, keys: ["id", "session_id", "thread_id"])
                    cwd = firstNonEmptyString(in: payload, keys: ["cwd", "working_directory"])
                    let parentId = firstNonEmptyString(in: payload, keys: ["parent_thread_id", "parentThreadId", "attached_thread_parent_id"])
                    if parentId != nil {
                        isSubagent = true
                    }
                    if let sourceDict = payload["source"] as? [String: Any] {
                        if sourceDict["subagent"] != nil {
                            isSubagent = true
                        }
                        if sourceDict["internal"] != nil {
                            isInternal = true
                        }
                    } else if let sourceStr = payload["source"] as? String {
                        if sourceStr.lowercased().contains("subagent") {
                            isSubagent = true
                        }
                        if isCodexInternalSource(source: sourceStr, threadSource: nil) {
                            isInternal = true
                        }
                    }
                    if let threadSourceStr = payload["thread_source"] as? String {
                        if threadSourceStr.lowercased().contains("subagent") {
                            isSubagent = true
                        }
                        if isCodexInternalSource(source: nil, threadSource: threadSourceStr) {
                            isInternal = true
                        }
                    }
                    if isCodexInternalMemoryCwd(cwd) {
                        isInternal = true
                    }
                    if let rawName = firstNonEmptyString(in: payload, keys: ["thread_name", "title"]) {
                        if isCodexInternalPrompt(rawName) {
                            isInternal = true
                        }
                        if BrownieIgnoreTag.matches(rawName, stripBootstrap: false) {
                            isIgnored = true
                        }
                    }
                } else if entryType == "event_msg",
                          (payload["type"] as? String) == "user_message",
                          let message = payload["message"] as? String {
                    if !checkedFirstUserMessageForInternal {
                        if isCodexInternalPrompt(message) {
                            isInternal = true
                            checkedFirstUserMessageForInternal = true
                        } else if !TaskTitleExtractor.stripBootstrapNoise(from: message).isEmpty {
                            checkedFirstUserMessageForInternal = true
                        }
                    }
                    if BrownieIgnoreTag.matches(message, stripBootstrap: true) {
                        isIgnored = true
                    }
                } else if entryType == "response_item",
                          (payload["type"] as? String) == "message" {
                    let role = (payload["role"] as? String)?.lowercased()
                    if role == "developer" || role == "system" {
                        if let messageText = extractCodexMessageText(from: payload["content"]),
                           isCodexInternalPrompt(messageText) {
                            isInternal = true
                        }
                    } else if role == "user" {
                        if !checkedFirstUserMessageForInternal,
                           let messageText = extractCodexMessageText(from: payload["content"]) {
                            if isCodexInternalPrompt(messageText) {
                                isInternal = true
                                checkedFirstUserMessageForInternal = true
                            } else if !TaskTitleExtractor.stripBootstrapNoise(from: messageText).isEmpty {
                                checkedFirstUserMessageForInternal = true
                            }
                        }
                        if codexMessageContentContainsIgnoreTag(payload["content"]) {
                            isIgnored = true
                        }
                    }
                }

                if didParseSessionMeta && (isSubagent || isInternal || isIgnored) {
                    break
                }
            }
        }

        if sessionId == nil {
            sessionId = extractTrailingUUID(fromFilename: fileURL.lastPathComponent)
        }
        return (sessionId, cwd, isSubagent, isInternal, isIgnored)
    }

    private static func extractTrailingUUID(fromFilename filename: String) -> String? {
        guard filename.hasSuffix(".jsonl") else { return nil }
        let stem = String(filename.dropLast(".jsonl".count))
        guard stem.count >= 36 else { return nil }
        let suffix = String(stem.suffix(36))
        guard UUID(uuidString: suffix) != nil else { return nil }
        return suffix
    }

    private static func resolveRolloutURL(_ rawPath: String, codexHomes: [URL], homeDirectory: URL) -> URL {
        let expanded = expandTilde(rawPath, homeDirectory: homeDirectory)
        if expanded.hasPrefix("/") {
            return URL(fileURLWithPath: expanded)
        }
        let fm = FileManager.default
        for home in codexHomes {
            let candidate = home.appendingPathComponent(expanded)
            if fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        if let firstHome = codexHomes.first {
            return firstHome.appendingPathComponent(expanded)
        }
        return URL(fileURLWithPath: expanded)
    }

    private static func scanRecentCodexRolloutFiles(
        codexHomes: [URL],
        now: Date,
        trackedSessionIds: Set<String>,
        maxDiscoveryAge: TimeInterval
    ) -> [(url: URL, modificationDate: Date)] {
        let fm = FileManager.default
        let dayDirs = recentSessionDateComponents(now: now)
        var seenPaths = Set<String>()
        var results: [(url: URL, modificationDate: Date)] = []

        for home in codexHomes {
            let sessionsRoot = home.appendingPathComponent("sessions", isDirectory: true)
            for parts in dayDirs {
                let dayDir = sessionsRoot
                    .appendingPathComponent(parts.year, isDirectory: true)
                    .appendingPathComponent(parts.month, isDirectory: true)
                    .appendingPathComponent(parts.day, isDirectory: true)
                guard let fileNames = try? fm.contentsOfDirectory(atPath: dayDir.path) else {
                    continue
                }
                for name in fileNames where name.hasPrefix("rollout-") && name.hasSuffix(".jsonl") {
                    let fileURL = dayDir.appendingPathComponent(name)
                    let stdPath = fileURL.standardizedFileURL.path
                    guard seenPaths.insert(stdPath).inserted else {
                        continue
                    }
                    guard let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
                          let modDate = attrs[.modificationDate] as? Date else {
                        continue
                    }
                    let isFresh = now.timeIntervalSince(modDate) <= maxDiscoveryAge
                    let matchesTracked = trackedSessionIds.contains(where: { name.contains($0) })
                    if isFresh || matchesTracked {
                        results.append((url: fileURL, modificationDate: modDate))
                    }
                }
            }
        }

        results.sort { $0.modificationDate > $1.modificationDate }
        return results
    }

    private static func recentSessionDateComponents(now: Date) -> [(year: String, month: String, day: String)] {
        var calendars: [Calendar] = [Calendar.current]
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        calendars.append(utcCalendar)

        let offsets: [TimeInterval] = [0, -86_400]
        var seen = Set<String>()
        var results: [(year: String, month: String, day: String)] = []

        for cal in calendars {
            for offset in offsets {
                let target = now.addingTimeInterval(offset)
                let comps = cal.dateComponents([.year, .month, .day], from: target)
                guard let y = comps.year, let m = comps.month, let d = comps.day else { continue }
                let ys = String(format: "%04d", y)
                let ms = String(format: "%02d", m)
                let ds = String(format: "%02d", d)
                let key = "\(ys)-\(ms)-\(ds)"
                if seen.insert(key).inserted {
                    results.append((year: ys, month: ms, day: ds))
                }
            }
        }

        return results
    }

    private static func readTail(
        of fileURL: URL,
        maxBytes: Int
    ) -> (data: Data, startsMidLine: Bool, fileSize: UInt64)? {
        guard maxBytes > 0, let handle = try? FileHandle(forReadingFrom: fileURL) else {
            return nil
        }
        defer {
            try? handle.close()
        }
        guard let fileSize = try? handle.seekToEnd() else {
            return nil
        }
        guard fileSize > 0 else {
            return (Data(), false, 0)
        }
        let maxBytesU64 = UInt64(maxBytes)
        let start = fileSize > maxBytesU64 ? fileSize - maxBytesU64 : 0
        let count = Int(fileSize - start)
        do {
            try handle.seek(toOffset: start)
            let data = try handle.read(upToCount: count) ?? Data()
            return (data, start > 0, fileSize)
        } catch {
            return nil
        }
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

    // MARK: - Antigravity Metadata Helpers (Cross-Platform)

    public static func parseAntigravityTimestamp(_ raw: String?) -> Date? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }

        if let epoch = Double(trimmed), epoch > 0 {
            let seconds = epoch > 1_000_000_000_000 ? epoch / 1000.0 : epoch
            return Date(timeIntervalSince1970: seconds)
        }

        var normalized = trimmed
        if let spaceIdx = normalized.firstIndex(of: " ") {
            normalized.replaceSubrange(spaceIdx...spaceIdx, with: "T")
        }
        // Expand "+00" / "-08" offsets to "+00:00" / "-08:00".
        if normalized.count >= 3 {
            let tail3 = normalized.suffix(3)
            let first = tail3[tail3.startIndex]
            let digits = tail3.dropFirst()
            if (first == "+" || first == "-"),
               digits.allSatisfy({ $0.isASCII && $0.isNumber }) {
                normalized.append(":00")
            }
        }

        let fracFormatter = ISO8601DateFormatter()
        fracFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fracFormatter.date(from: normalized) {
            return date
        }

        let baseFormatter = ISO8601DateFormatter()
        baseFormatter.formatOptions = [.withInternetDateTime]
        if let date = baseFormatter.date(from: normalized) {
            return date
        }

        // If fractional seconds have more than 3 digits and a platform parser is strict, trim fractional precision to milliseconds.
        if let dotIdx = normalized.firstIndex(of: ".") {
            let afterDot = normalized[normalized.index(after: dotIdx)...]
            if let tzIdx = afterDot.firstIndex(where: { $0 == "+" || $0 == "-" || $0 == "Z" || $0 == "z" }) {
                let frac = afterDot[..<tzIdx]
                if frac.count > 3 && frac.allSatisfy({ $0.isASCII && $0.isNumber }) {
                    let trimmedFrac = frac.prefix(3)
                    let shortened = String(normalized[...dotIdx]) + trimmedFrac + normalized[tzIdx...]
                    if let date = fracFormatter.date(from: shortened) {
                        return date
                    }
                }
            }
        }

        return nil
    }

    public static func parseAntigravityWorkspaceCwd(_ rawWorkspaceURIs: String?) -> String? {
        guard let trimmed = rawWorkspaceURIs?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let items = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else {
            return nil
        }

        for item in items {
            guard let rawURI = (item as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawURI.isEmpty else {
                continue
            }
            if let url = URL(string: rawURI), url.isFileURL {
                let path = url.path.trimmingCharacters(in: .whitespacesAndNewlines)
                if !path.isEmpty {
                    return path
                }
            } else if rawURI.hasPrefix("/") {
                return rawURI
            }
        }
        return nil
    }

    public static func classifyAntigravityStatus(
        statusText: String?,
        notFullyIdle: Bool,
        killed: Bool
    ) -> AntigravityRuntimeState? {
        if killed {
            return .idle
        }
        let upper = (statusText ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if upper.contains("WAITING") || upper.contains("APPROVAL") || upper.contains("INPUT") {
            return .waiting
        }
        if upper.contains("RUNNING") || notFullyIdle {
            return .running
        }
        if upper == "CASCADE_RUN_STATUS_IDLE" && !notFullyIdle {
            return .idle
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

    private static func tableColumns(in db: OpaquePointer, table: String) -> Set<String> {
        var stmt: OpaquePointer?
        let sql = "PRAGMA table_info(\(table));"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let prepared = stmt else {
            if let stmt { sqlite3_finalize(stmt) }
            return []
        }
        defer { sqlite3_finalize(prepared) }

        var cols = Set<String>()
        while sqlite3_step(prepared) == SQLITE_ROW {
            if let colName = columnString(prepared, index: 1) {
                cols.insert(colName)
            }
        }
        return cols
    }

    private static func columnTimestampSeconds(_ stmt: OpaquePointer, index: Int32) -> TimeInterval? {
        let colType = sqlite3_column_type(stmt, index)
        guard colType != SQLITE_NULL else {
            return nil
        }
        let rawValue: Double
        if colType == SQLITE_INTEGER {
            rawValue = Double(sqlite3_column_int64(stmt, index))
        } else if colType == SQLITE_FLOAT {
            rawValue = sqlite3_column_double(stmt, index)
        } else if let text = columnString(stmt, index: index), let parsed = Double(text) {
            rawValue = parsed
        } else {
            return nil
        }
        guard rawValue > 0 else {
            return nil
        }
        if rawValue > 1_000_000_000_000 {
            return rawValue / 1000.0
        }
        return rawValue
    }

    private static func resolveCodexDBTitle(
        name: String?,
        title: String?,
        preview: String?,
        firstUserMessage: String?
    ) -> ResolvedConversationTitle? {
        if let name, let cleaned = TaskTitleExtractor.cleanConversationTitle(name) {
            return ResolvedConversationTitle(title: cleaned, source: .canonical)
        }
        if let title {
            if looksLikeRawPrompt(title, firstUserMessage: firstUserMessage) {
                if let promptTitle = TaskTitleExtractor.extractFromPromptOnly(title, maxLength: 40) {
                    return ResolvedConversationTitle(title: promptTitle, source: .prompt)
                }
            } else if let cleaned = TaskTitleExtractor.cleanConversationTitle(title) {
                return ResolvedConversationTitle(title: cleaned, source: .canonical)
            }
        }
        if let preview {
            if looksLikeRawPrompt(preview, firstUserMessage: firstUserMessage) {
                if let promptTitle = TaskTitleExtractor.extractFromPromptOnly(preview, maxLength: 40) {
                    return ResolvedConversationTitle(title: promptTitle, source: .prompt)
                }
            } else if let cleaned = TaskTitleExtractor.cleanConversationTitle(preview) {
                return ResolvedConversationTitle(title: cleaned, source: .canonical)
            }
        }
        if let firstUserMessage,
           let promptTitle = TaskTitleExtractor.extractFromPromptOnly(firstUserMessage, maxLength: 40) {
            return ResolvedConversationTitle(title: promptTitle, source: .prompt)
        }
        return nil
    }

    public static func queryCodexStateDatabase(at dbURL: URL, sessionId: String) -> ResolvedConversationTitle? {
        guard let db = openReadOnlySQLite(at: dbURL) else {
            return nil
        }
        defer { sqlite3_close(db) }

        let available = tableColumns(in: db, table: "threads")
        guard available.contains("id") else {
            return nil
        }

        let desired = ["name", "title", "preview", "first_user_message"]
        let selected = desired.filter { available.contains($0) }
        guard !selected.isEmpty else {
            return nil
        }

        let indexByCol = Dictionary(uniqueKeysWithValues: selected.enumerated().map { ($0.element, Int32($0.offset)) })
        let sql = "SELECT \(selected.joined(separator: ", ")) FROM threads WHERE id = ? LIMIT 1;"

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let prepared = stmt else {
            if let stmt { sqlite3_finalize(stmt) }
            return nil
        }
        defer { sqlite3_finalize(prepared) }

        sqlite3_bind_text(prepared, 1, sessionId, -1, sqliteTransient)
        guard sqlite3_step(prepared) == SQLITE_ROW else {
            return nil
        }

        let name = indexByCol["name"].flatMap { columnString(prepared, index: $0) }
        let title = indexByCol["title"].flatMap { columnString(prepared, index: $0) }
        let preview = indexByCol["preview"].flatMap { columnString(prepared, index: $0) }
        let firstMsg = indexByCol["first_user_message"].flatMap { columnString(prepared, index: $0) }
        return resolveCodexDBTitle(name: name, title: title, preview: preview, firstUserMessage: firstMsg)
    }

    public static func queryCodexStateDatabaseIgnoreInfo(
        at dbURL: URL,
        sessionId: String
    ) -> (isIgnored: Bool, rolloutPath: String?)? {
        guard let db = openReadOnlySQLite(at: dbURL) else {
            return nil
        }
        defer { sqlite3_close(db) }

        let available = tableColumns(in: db, table: "threads")
        guard available.contains("id") else {
            return nil
        }

        let desired = ["name", "title", "preview", "first_user_message", "rollout_path", "source", "thread_source", "cwd"]
        let selected = desired.filter { available.contains($0) }
        guard !selected.isEmpty else {
            return nil
        }

        let indexByCol = Dictionary(uniqueKeysWithValues: selected.enumerated().map { ($0.element, Int32($0.offset)) })
        let sql = "SELECT \(selected.joined(separator: ", ")) FROM threads WHERE id = ? LIMIT 1;"

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let prepared = stmt else {
            if let stmt { sqlite3_finalize(stmt) }
            return nil
        }
        defer { sqlite3_finalize(prepared) }

        sqlite3_bind_text(prepared, 1, sessionId, -1, sqliteTransient)
        guard sqlite3_step(prepared) == SQLITE_ROW else {
            return nil
        }

        let name = indexByCol["name"].flatMap { columnString(prepared, index: $0) }
        let title = indexByCol["title"].flatMap { columnString(prepared, index: $0) }
        let preview = indexByCol["preview"].flatMap { columnString(prepared, index: $0) }
        let firstMsg = indexByCol["first_user_message"].flatMap { columnString(prepared, index: $0) }
        let rolloutPath = indexByCol["rollout_path"].flatMap { columnString(prepared, index: $0) }
        let source = indexByCol["source"].flatMap { columnString(prepared, index: $0) }
        let threadSource = indexByCol["thread_source"].flatMap { columnString(prepared, index: $0) }
        let cwd = indexByCol["cwd"].flatMap { columnString(prepared, index: $0) }
        let isIgnored = BrownieIgnoreTag.matches(name, stripBootstrap: false)
            || BrownieIgnoreTag.matches(title, stripBootstrap: false)
            || BrownieIgnoreTag.matches(preview, stripBootstrap: true)
            || BrownieIgnoreTag.matches(firstMsg, stripBootstrap: true)
            || isCodexInternalSource(source: source, threadSource: threadSource)
            || isCodexInternalMemoryCwd(cwd)
        return (isIgnored: isIgnored, rolloutPath: rolloutPath)
    }

    public static func queryRecentCodexThreads(
        at dbURL: URL,
        trackedSessionIds: Set<String> = [],
        limit: Int = 30
    ) -> [CodexStateDBThread] {
        guard let db = openReadOnlySQLite(at: dbURL) else {
            return []
        }
        defer { sqlite3_close(db) }

        let available = tableColumns(in: db, table: "threads")
        guard available.contains("id") else {
            return []
        }

        let desired = [
            "id",
            "rollout_path",
            "updated_at",
            "updated_at_ms",
            "source",
            "thread_source",
            "cwd",
            "name",
            "title",
            "preview",
            "first_user_message",
            "archived",
            "attached_thread_parent_id"
        ]
        let selected = desired.filter { available.contains($0) }
        let indexByCol = Dictionary(uniqueKeysWithValues: selected.enumerated().map { ($0.element, Int32($0.offset)) })
        let selectList = selected.joined(separator: ", ")

        let hasArchived = available.contains("archived")
        let whereClause = hasArchived ? "WHERE COALESCE(archived, 0) = 0" : ""
        let orderClause: String
        if available.contains("updated_at_ms") {
            orderClause = "ORDER BY updated_at_ms DESC"
        } else if available.contains("updated_at") {
            orderClause = "ORDER BY updated_at DESC"
        } else {
            orderClause = ""
        }

        func readThread(from stmt: OpaquePointer) -> CodexStateDBThread? {
            guard let idIdx = indexByCol["id"],
                  let id = columnString(stmt, index: idIdx) else {
                return nil
            }
            if let archivedIdx = indexByCol["archived"],
               sqlite3_column_type(stmt, archivedIdx) != SQLITE_NULL,
               sqlite3_column_int(stmt, archivedIdx) != 0 {
                return nil
            }

            let rolloutPath = indexByCol["rollout_path"].flatMap { columnString(stmt, index: $0) }
            let cwd = indexByCol["cwd"].flatMap { columnString(stmt, index: $0) }
            let source = indexByCol["source"].flatMap { columnString(stmt, index: $0) }
            let threadSource = indexByCol["thread_source"].flatMap { columnString(stmt, index: $0) }
            let parentId = indexByCol["attached_thread_parent_id"].flatMap { columnString(stmt, index: $0) }
            let name = indexByCol["name"].flatMap { columnString(stmt, index: $0) }
            let title = indexByCol["title"].flatMap { columnString(stmt, index: $0) }
            let preview = indexByCol["preview"].flatMap { columnString(stmt, index: $0) }
            let firstMsg = indexByCol["first_user_message"].flatMap { columnString(stmt, index: $0) }

            let updatedSec = indexByCol["updated_at"].flatMap { columnTimestampSeconds(stmt, index: $0) } ?? 0
            let updatedMsSec = indexByCol["updated_at_ms"].flatMap { columnTimestampSeconds(stmt, index: $0) } ?? 0
            let bestEpoch = max(updatedSec, updatedMsSec)
            let updatedAt = bestEpoch > 0 ? Date(timeIntervalSince1970: bestEpoch) : .distantPast

            let resolvedTitle = resolveCodexDBTitle(
                name: name,
                title: title,
                preview: preview,
                firstUserMessage: firstMsg
            )
            let subagent = isCodexSubagent(
                source: source,
                threadSource: threadSource,
                attachedThreadParentId: parentId
            )
            let hasCustomUserName = name.map {
                let trimmed = $0.trimmingCharacters(in: .whitespacesAndNewlines)
                return !trimmed.isEmpty && !isCodexInternalPrompt(trimmed)
            } ?? false
            let internalByMeta = isCodexInternalSource(source: source, threadSource: threadSource)
                || isCodexInternalMemoryCwd(cwd)
            let isInternal = internalByMeta || (!hasCustomUserName && (
                isCodexInternalPrompt(name)
                    || isCodexInternalPrompt(title)
                    || isCodexInternalPrompt(preview)
                    || isCodexInternalPrompt(firstMsg)
            ))
            let isIgnored = BrownieIgnoreTag.matches(name, stripBootstrap: false)
                || BrownieIgnoreTag.matches(title, stripBootstrap: false)
                || BrownieIgnoreTag.matches(preview, stripBootstrap: true)
                || BrownieIgnoreTag.matches(firstMsg, stripBootstrap: true)

            return CodexStateDBThread(
                sessionId: id,
                rolloutPath: rolloutPath,
                cwd: cwd,
                updatedAt: updatedAt,
                source: source,
                threadSource: threadSource,
                attachedThreadParentId: parentId,
                title: resolvedTitle,
                isSubagent: subagent,
                isInternal: isInternal,
                isIgnored: isIgnored
            )
        }

        var results: [CodexStateDBThread] = []
        var seenIds = Set<String>()

        let clampedLimit = max(1, limit)
        let mainSQL = "SELECT \(selectList) FROM threads \(whereClause) \(orderClause) LIMIT ?;"
        var mainStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, mainSQL, -1, &mainStmt, nil) == SQLITE_OK, let prepared = mainStmt {
            defer { sqlite3_finalize(prepared) }
            sqlite3_bind_int(prepared, 1, Int32(clampedLimit))
            while sqlite3_step(prepared) == SQLITE_ROW {
                if let thread = readThread(from: prepared), seenIds.insert(thread.sessionId).inserted {
                    results.append(thread)
                }
            }
        } else if let mainStmt {
            sqlite3_finalize(mainStmt)
        }

        let missingTracked = trackedSessionIds.subtracting(seenIds)
        if !missingTracked.isEmpty {
            let trackedSQL = "SELECT \(selectList) FROM threads WHERE id = ? LIMIT 1;"
            var trackedStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, trackedSQL, -1, &trackedStmt, nil) == SQLITE_OK, let prepared = trackedStmt {
                defer { sqlite3_finalize(prepared) }
                for id in missingTracked {
                    sqlite3_reset(prepared)
                    sqlite3_clear_bindings(prepared)
                    sqlite3_bind_text(prepared, 1, id, -1, sqliteTransient)
                    if sqlite3_step(prepared) == SQLITE_ROW,
                       let thread = readThread(from: prepared),
                       seenIds.insert(thread.sessionId).inserted {
                        results.append(thread)
                    }
                }
            } else if let trackedStmt {
                sqlite3_finalize(trackedStmt)
            }
        }

        return results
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

    public static func queryAntigravitySummariesDatabaseIsIgnored(at dbURL: URL, conversationId: String) -> Bool {
        guard let db = openReadOnlySQLite(at: dbURL) else {
            return false
        }
        defer { sqlite3_close(db) }

        let available = tableColumns(in: db, table: "conversation_summaries")
        guard available.contains("conversation_id") else {
            return false
        }

        let desired = ["title", "preview"]
        let selected = desired.filter { available.contains($0) }
        guard !selected.isEmpty else {
            return false
        }

        let indexByCol = Dictionary(uniqueKeysWithValues: selected.enumerated().map { ($0.element, Int32($0.offset)) })
        let sql = "SELECT \(selected.joined(separator: ", ")) FROM conversation_summaries WHERE conversation_id = ? LIMIT 1;"

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let prepared = stmt else {
            if let stmt { sqlite3_finalize(stmt) }
            return false
        }
        defer { sqlite3_finalize(prepared) }

        sqlite3_bind_text(prepared, 1, conversationId, -1, sqliteTransient)
        guard sqlite3_step(prepared) == SQLITE_ROW else {
            return false
        }

        let rawTitle = indexByCol["title"].flatMap { columnString(prepared, index: $0) }
        let rawPreview = indexByCol["preview"].flatMap { columnString(prepared, index: $0) }
        return BrownieIgnoreTag.matches(rawTitle, stripBootstrap: false)
            || BrownieIgnoreTag.matches(rawPreview, stripBootstrap: true)
    }

    public static func queryAntigravityRuntimeState(at dbURL: URL, conversationId: String) -> AntigravityRuntimeState? {
        guard let db = openReadOnlySQLite(at: dbURL) else {
            return nil
        }
        defer { sqlite3_close(db) }

        let available = tableColumns(in: db, table: "conversation_summaries")
        guard available.contains("conversation_id"), available.contains("status") else {
            return nil
        }

        let desired = ["status", "not_fully_idle", "killed"]
        let selected = desired.filter { available.contains($0) }
        let idxByCol = Dictionary(uniqueKeysWithValues: selected.enumerated().map { ($0.element, Int32($0.offset)) })
        let sql = "SELECT \(selected.joined(separator: ", ")) FROM conversation_summaries WHERE conversation_id = ? LIMIT 1;"

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let prepared = stmt else {
            if let stmt { sqlite3_finalize(stmt) }
            return nil
        }
        defer { sqlite3_finalize(prepared) }

        sqlite3_bind_text(prepared, 1, conversationId, -1, sqliteTransient)
        guard sqlite3_step(prepared) == SQLITE_ROW else {
            return nil
        }

        let statusText = idxByCol["status"].flatMap { columnString(prepared, index: $0) }
        let notFullyIdle = idxByCol["not_fully_idle"].map { sqlite3_column_int(prepared, $0) != 0 } ?? false
        let killed = idxByCol["killed"].map { sqlite3_column_int(prepared, $0) != 0 } ?? false

        let ownState = classifyAntigravityStatus(
            statusText: statusText,
            notFullyIdle: notFullyIdle,
            killed: killed
        )
        if killed {
            return .idle
        }
        if ownState == .waiting {
            return .waiting
        }

        if available.contains("parent_conversation_id") {
            let childSQL = "SELECT \(selected.joined(separator: ", ")) FROM conversation_summaries WHERE parent_conversation_id = ?;"
            var childStmt: OpaquePointer?
            var hasRunningChild = false
            if sqlite3_prepare_v2(db, childSQL, -1, &childStmt, nil) == SQLITE_OK, let childPrepared = childStmt {
                defer { sqlite3_finalize(childPrepared) }
                sqlite3_bind_text(childPrepared, 1, conversationId, -1, sqliteTransient)
                while sqlite3_step(childPrepared) == SQLITE_ROW {
                    let cKilled = idxByCol["killed"].map { sqlite3_column_int(childPrepared, $0) != 0 } ?? false
                    if cKilled {
                        continue
                    }
                    let cStatus = idxByCol["status"].flatMap { columnString(childPrepared, index: $0) }
                    let cNotFullyIdle = idxByCol["not_fully_idle"].map { sqlite3_column_int(childPrepared, $0) != 0 } ?? false
                    if let cState = classifyAntigravityStatus(
                        statusText: cStatus,
                        notFullyIdle: cNotFullyIdle,
                        killed: false
                    ) {
                        if cState == .waiting {
                            return .waiting
                        }
                        if cState == .running {
                            hasRunningChild = true
                        }
                    }
                }
            } else if let childStmt {
                sqlite3_finalize(childStmt)
            }
            if hasRunningChild {
                return .running
            }
        }

        return ownState
    }

    public static func queryRecentAntigravityThreads(
        at dbURL: URL,
        trackedSessionIds: Set<String> = [],
        limit: Int = 30
    ) -> [DiscoveredAntigravityThread] {
        guard let db = openReadOnlySQLite(at: dbURL) else {
            return []
        }
        defer { sqlite3_close(db) }

        let available = tableColumns(in: db, table: "conversation_summaries")
        guard available.contains("conversation_id"), available.contains("status") else {
            return []
        }

        func mergeState(_ lhs: AntigravityRuntimeState?, _ rhs: AntigravityRuntimeState?) -> AntigravityRuntimeState? {
            guard let lhs else { return rhs }
            guard let rhs else { return lhs }
            if lhs == .waiting || rhs == .waiting { return .waiting }
            if lhs == .running || rhs == .running { return .running }
            return .idle
        }

        // Step 1: Aggregate active child subagents by parent_conversation_id.
        var childAggregate: [String: (state: AntigravityRuntimeState, latestModDate: Date)] = [:]
        if available.contains("parent_conversation_id") {
            let childDesired = ["parent_conversation_id", "status", "not_fully_idle", "killed", "last_modified_time"]
            let childSelected = childDesired.filter { available.contains($0) }
            let cIdx = Dictionary(uniqueKeysWithValues: childSelected.enumerated().map { ($0.element, Int32($0.offset)) })
            var conditions = ["COALESCE(parent_conversation_id, '') != ''"]
            if available.contains("killed") {
                conditions.append("COALESCE(killed, 0) = 0")
            }
            if available.contains("not_fully_idle") {
                conditions.append("(status != 'CASCADE_RUN_STATUS_IDLE' OR COALESCE(not_fully_idle, 0) != 0)")
            } else {
                conditions.append("status != 'CASCADE_RUN_STATUS_IDLE'")
            }
            let childSQL = "SELECT \(childSelected.joined(separator: ", ")) FROM conversation_summaries WHERE \(conditions.joined(separator: " AND "));"
            var childStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, childSQL, -1, &childStmt, nil) == SQLITE_OK, let prepared = childStmt {
                defer { sqlite3_finalize(prepared) }
                while sqlite3_step(prepared) == SQLITE_ROW {
                    guard let parentIdx = cIdx["parent_conversation_id"],
                          let parentId = columnString(prepared, index: parentIdx) else {
                        continue
                    }
                    let cKilled = cIdx["killed"].map { sqlite3_column_int(prepared, $0) != 0 } ?? false
                    if cKilled { continue }
                    let cStatus = cIdx["status"].flatMap { columnString(prepared, index: $0) }
                    let cNotFullyIdle = cIdx["not_fully_idle"].map { sqlite3_column_int(prepared, $0) != 0 } ?? false
                    guard let state = classifyAntigravityStatus(statusText: cStatus, notFullyIdle: cNotFullyIdle, killed: false),
                          state == .waiting || state == .running else {
                        continue
                    }
                    let modDate = cIdx["last_modified_time"].flatMap { parseAntigravityTimestamp(columnString(prepared, index: $0)) } ?? .distantPast
                    if let existing = childAggregate[parentId] {
                        let merged = mergeState(existing.state, state) ?? state
                        childAggregate[parentId] = (merged, max(existing.latestModDate, modDate))
                    } else {
                        childAggregate[parentId] = (state, modDate)
                    }
                }
            } else if let childStmt {
                sqlite3_finalize(childStmt)
            }
        }

        // Step 2: Query root conversations (plus any explicitly tracked session IDs).
        let desired = [
            "conversation_id",
            "title",
            "preview",
            "last_modified_time",
            "workspace_uris",
            "status",
            "parent_conversation_id",
            "nesting_depth",
            "not_fully_idle",
            "killed"
        ]
        let selected = desired.filter { available.contains($0) }
        let idxByCol = Dictionary(uniqueKeysWithValues: selected.enumerated().map { ($0.element, Int32($0.offset)) })
        let selectList = selected.joined(separator: ", ")

        var rootFilters: [String] = []
        if available.contains("parent_conversation_id") {
            rootFilters.append("COALESCE(parent_conversation_id, '') = ''")
        }
        if available.contains("nesting_depth") {
            rootFilters.append("COALESCE(nesting_depth, 0) = 0")
        }
        let whereClause = rootFilters.isEmpty ? "" : "WHERE \(rootFilters.joined(separator: " AND "))"
        let orderClause = available.contains("last_modified_time") ? "ORDER BY last_modified_time DESC" : ""

        func readThread(from stmt: OpaquePointer) -> DiscoveredAntigravityThread? {
            guard let idIdx = idxByCol["conversation_id"],
                  let sessionId = columnString(stmt, index: idIdx) else {
                return nil
            }
            let statusText = idxByCol["status"].flatMap { columnString(stmt, index: $0) }
            let notFullyIdle = idxByCol["not_fully_idle"].map { sqlite3_column_int(stmt, $0) != 0 } ?? false
            let killed = idxByCol["killed"].map { sqlite3_column_int(stmt, $0) != 0 } ?? false
            let ownState = classifyAntigravityStatus(statusText: statusText, notFullyIdle: notFullyIdle, killed: killed)
            let childInfo = killed ? nil : childAggregate[sessionId]

            let effectiveState: AntigravityRuntimeState?
            if killed {
                effectiveState = .idle
            } else if ownState == .waiting {
                effectiveState = .waiting
            } else if let childInfo {
                effectiveState = mergeState(ownState, childInfo.state)
            } else {
                effectiveState = ownState
            }
            guard let runtimeState = effectiveState else {
                return nil
            }

            let rawTitle = idxByCol["title"].flatMap { columnString(stmt, index: $0) }
            let rawPreview = idxByCol["preview"].flatMap { columnString(stmt, index: $0) }
            let resolvedTitle: ResolvedConversationTitle? = {
                if let rawTitle, let cleaned = TaskTitleExtractor.cleanConversationTitle(rawTitle) {
                    return ResolvedConversationTitle(title: cleaned, source: .canonical)
                }
                if let rawPreview {
                    if looksLikeRawPrompt(rawPreview, firstUserMessage: nil) {
                        if let promptTitle = TaskTitleExtractor.extractFromPromptOnly(rawPreview, maxLength: 40) {
                            return ResolvedConversationTitle(title: promptTitle, source: .prompt)
                        }
                    } else if let promptTitle = TaskTitleExtractor.extractFromPromptOnly(rawPreview, maxLength: 40) {
                        return ResolvedConversationTitle(title: promptTitle, source: .prompt)
                    } else if let cleaned = TaskTitleExtractor.cleanConversationTitle(rawPreview) {
                        return ResolvedConversationTitle(title: cleaned, source: .canonical)
                    }
                }
                return nil
            }()

            let cwd = idxByCol["workspace_uris"].flatMap { parseAntigravityWorkspaceCwd(columnString(stmt, index: $0)) }
            let ownUpdatedAt = idxByCol["last_modified_time"].flatMap { parseAntigravityTimestamp(columnString(stmt, index: $0)) } ?? .distantPast
            let updatedAt = max(ownUpdatedAt, childInfo?.latestModDate ?? .distantPast)
            let isIgnored = BrownieIgnoreTag.matches(rawTitle, stripBootstrap: false)
                || BrownieIgnoreTag.matches(rawPreview, stripBootstrap: true)

            return DiscoveredAntigravityThread(
                sessionId: sessionId,
                title: resolvedTitle,
                cwd: cwd,
                updatedAt: updatedAt,
                runtimeState: runtimeState,
                isIgnored: isIgnored
            )
        }

        var results: [DiscoveredAntigravityThread] = []
        var seenIds = Set<String>()

        let clampedLimit = max(1, limit)
        let mainSQL = "SELECT \(selectList) FROM conversation_summaries \(whereClause) \(orderClause) LIMIT ?;"
        var mainStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, mainSQL, -1, &mainStmt, nil) == SQLITE_OK, let prepared = mainStmt {
            defer { sqlite3_finalize(prepared) }
            sqlite3_bind_int(prepared, 1, Int32(clampedLimit))
            while sqlite3_step(prepared) == SQLITE_ROW {
                if let thread = readThread(from: prepared), seenIds.insert(thread.sessionId).inserted {
                    results.append(thread)
                }
            }
        } else if let mainStmt {
            sqlite3_finalize(mainStmt)
        }

        let missingTracked = trackedSessionIds.subtracting(seenIds)
        if !missingTracked.isEmpty {
            let trackedSQL = "SELECT \(selectList) FROM conversation_summaries WHERE conversation_id = ? LIMIT 1;"
            var trackedStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, trackedSQL, -1, &trackedStmt, nil) == SQLITE_OK, let prepared = trackedStmt {
                defer { sqlite3_finalize(prepared) }
                for id in missingTracked {
                    sqlite3_reset(prepared)
                    sqlite3_clear_bindings(prepared)
                    sqlite3_bind_text(prepared, 1, id, -1, sqliteTransient)
                    if sqlite3_step(prepared) == SQLITE_ROW,
                       let thread = readThread(from: prepared),
                       seenIds.insert(thread.sessionId).inserted {
                        results.append(thread)
                    }
                }
            } else if let trackedStmt {
                sqlite3_finalize(trackedStmt)
            }
        }

        return results
    }
    #endif
}
