import Foundation

public enum AgentSource: String, Codable, Sendable, CaseIterable {
    case codex
    case antigravity

    public var displayName: String {
        switch self {
        case .codex:
            return "Codex"
        case .antigravity:
            return "Antigravity"
        }
    }
}

public enum AgentStatus: String, Codable, Sendable, CaseIterable {
    case running
    case waiting
    case done
    case error
    case ended
    case freeing
}

public struct DiffFileStat: Codable, Sendable, Equatable, Identifiable {
    public var id: String { path }
    public let path: String
    public let added: Int
    public let deleted: Int

    public init(path: String, added: Int, deleted: Int) {
        self.path = path
        self.added = added
        self.deleted = deleted
    }
}

public struct HookEvent: Codable, Sendable, Equatable {
    public let source: AgentSource
    public let eventName: String
    public let sessionId: String
    public let cwd: String?
    public let promptText: String?
    public let pendingCommand: String?
    public let summary: String?
    public let status: AgentStatus
    public let timestamp: Date
    public let shouldUpdateTitle: Bool
    public let clientApp: String?
    public let deepLinkURL: String?

    public init(
        source: AgentSource,
        eventName: String,
        sessionId: String,
        cwd: String? = nil,
        promptText: String? = nil,
        pendingCommand: String? = nil,
        summary: String? = nil,
        status: AgentStatus,
        timestamp: Date = Date(),
        shouldUpdateTitle: Bool = false,
        clientApp: String? = nil,
        deepLinkURL: String? = nil
    ) {
        self.source = source
        self.eventName = eventName
        self.sessionId = sessionId
        self.cwd = cwd
        self.promptText = promptText
        self.pendingCommand = pendingCommand
        self.summary = summary
        self.status = status
        self.timestamp = timestamp
        self.shouldUpdateTitle = shouldUpdateTitle
        self.clientApp = clientApp
        self.deepLinkURL = deepLinkURL
    }
}

public struct SessionRecord: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public var source: AgentSource
    public var title: String
    public var isTitleCustom: Bool
    public var cwd: String?
    public var targetApp: String?
    public var status: AgentStatus
    public var startedAt: Date
    public var lastEventAt: Date
    public var endedAt: Date?
    public var pendingCommand: String?
    public var diffFiles: [DiffFileStat]
    public var totalAdded: Int
    public var totalDeleted: Int
    public var isArchived: Bool
    public var deepLinkURL: String?

    public init(
        id: String,
        source: AgentSource,
        title: String,
        isTitleCustom: Bool = false,
        cwd: String? = nil,
        targetApp: String? = nil,
        status: AgentStatus = .running,
        startedAt: Date = Date(),
        lastEventAt: Date = Date(),
        endedAt: Date? = nil,
        pendingCommand: String? = nil,
        diffFiles: [DiffFileStat] = [],
        totalAdded: Int = 0,
        totalDeleted: Int = 0,
        isArchived: Bool = false,
        deepLinkURL: String? = nil
    ) {
        self.id = id
        self.source = source
        self.title = title
        self.isTitleCustom = isTitleCustom
        self.cwd = cwd
        self.targetApp = targetApp
        self.status = status
        self.startedAt = startedAt
        self.lastEventAt = lastEventAt
        self.endedAt = endedAt
        self.pendingCommand = pendingCommand
        self.diffFiles = diffFiles
        self.totalAdded = totalAdded
        self.totalDeleted = totalDeleted
        self.isArchived = isArchived
        self.deepLinkURL = deepLinkURL
    }
}

public struct StickyNote: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var scope: String
    public var text: String
    public var isDone: Bool
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        scope: String,
        text: String,
        isDone: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.scope = scope
        self.text = text
        self.isDone = isDone
        self.createdAt = createdAt
    }
}

public enum BgmMode: String, Codable, Sendable, CaseIterable {
    case builtin
    case localFolder
}

public struct AppSettings: Codable, Sendable, Equatable {
    public var codexEnabled: Bool
    public var antigravityEnabled: Bool
    public var codexHasReceivedEvent: Bool
    public var sfxEnabled: Bool
    public var bgmEnabled: Bool
    public var bgmMode: BgmMode
    public var localOSTPath: String?
    public var localOSTBookmarkData: Data?
    public var doneNotificationMinSeconds: Int
    public var isFloatingPinned: Bool
    public var isMiniCollapsed: Bool
    public var floatingWindowX: Double?
    public var floatingWindowY: Double?

    public init(
        codexEnabled: Bool = true,
        antigravityEnabled: Bool = true,
        codexHasReceivedEvent: Bool = false,
        sfxEnabled: Bool = true,
        bgmEnabled: Bool = false,
        bgmMode: BgmMode = .builtin,
        localOSTPath: String? = nil,
        localOSTBookmarkData: Data? = nil,
        doneNotificationMinSeconds: Int = 20,
        isFloatingPinned: Bool = true,
        isMiniCollapsed: Bool = false,
        floatingWindowX: Double? = nil,
        floatingWindowY: Double? = nil
    ) {
        self.codexEnabled = codexEnabled
        self.antigravityEnabled = antigravityEnabled
        self.codexHasReceivedEvent = codexHasReceivedEvent
        self.sfxEnabled = sfxEnabled
        self.bgmEnabled = bgmEnabled
        self.bgmMode = bgmMode
        self.localOSTPath = localOSTPath
        self.localOSTBookmarkData = localOSTBookmarkData
        self.doneNotificationMinSeconds = doneNotificationMinSeconds
        self.isFloatingPinned = isFloatingPinned
        self.isMiniCollapsed = isMiniCollapsed
        self.floatingWindowX = floatingWindowX
        self.floatingWindowY = floatingWindowY
    }

    private enum CodingKeys: String, CodingKey {
        case codexEnabled
        case antigravityEnabled
        case codexHasReceivedEvent
        case sfxEnabled
        case bgmEnabled
        case bgmMode
        case localOSTPath
        case localOSTBookmarkData
        case doneNotificationMinSeconds
        case isFloatingPinned
        case isMiniCollapsed
        case floatingWindowX
        case floatingWindowY
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.codexEnabled = try container.decodeIfPresent(Bool.self, forKey: .codexEnabled) ?? true
        self.antigravityEnabled = try container.decodeIfPresent(Bool.self, forKey: .antigravityEnabled) ?? true
        self.codexHasReceivedEvent = try container.decodeIfPresent(Bool.self, forKey: .codexHasReceivedEvent) ?? false
        self.sfxEnabled = try container.decodeIfPresent(Bool.self, forKey: .sfxEnabled) ?? true
        self.bgmEnabled = try container.decodeIfPresent(Bool.self, forKey: .bgmEnabled) ?? false
        self.bgmMode = try container.decodeIfPresent(BgmMode.self, forKey: .bgmMode) ?? .builtin
        self.localOSTPath = try container.decodeIfPresent(String.self, forKey: .localOSTPath)
        self.localOSTBookmarkData = try container.decodeIfPresent(Data.self, forKey: .localOSTBookmarkData)
        self.doneNotificationMinSeconds = try container.decodeIfPresent(Int.self, forKey: .doneNotificationMinSeconds) ?? 20
        self.isFloatingPinned = try container.decodeIfPresent(Bool.self, forKey: .isFloatingPinned) ?? true
        self.isMiniCollapsed = try container.decodeIfPresent(Bool.self, forKey: .isMiniCollapsed) ?? false
        self.floatingWindowX = try container.decodeIfPresent(Double.self, forKey: .floatingWindowX)
        self.floatingWindowY = try container.decodeIfPresent(Double.self, forKey: .floatingWindowY)
    }
}

public struct PersistedState: Codable, Sendable, Equatable {
    public var sessions: [SessionRecord]
    public var notes: [StickyNote]
    public var freedTodayCount: Int
    public var freedCountDayKey: String
    public var settings: AppSettings
    public var activeFocusSessionId: String?
    public var returnStack: ReturnBreadcrumbStack

    public init(
        sessions: [SessionRecord] = [],
        notes: [StickyNote] = [],
        freedTodayCount: Int = 0,
        freedCountDayKey: String = "",
        settings: AppSettings = AppSettings(),
        activeFocusSessionId: String? = nil,
        returnStack: ReturnBreadcrumbStack = ReturnBreadcrumbStack()
    ) {
        self.sessions = sessions
        self.notes = notes
        self.freedTodayCount = freedTodayCount
        self.freedCountDayKey = freedCountDayKey
        self.settings = settings
        self.activeFocusSessionId = activeFocusSessionId
        self.returnStack = returnStack
    }

    private enum CodingKeys: String, CodingKey {
        case sessions
        case notes
        case freedTodayCount
        case freedCountDayKey
        case settings
        case activeFocusSessionId
        case returnStack
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.sessions = try container.decodeIfPresent([SessionRecord].self, forKey: .sessions) ?? []
        self.notes = try container.decodeIfPresent([StickyNote].self, forKey: .notes) ?? []
        self.freedTodayCount = try container.decodeIfPresent(Int.self, forKey: .freedTodayCount) ?? 0
        self.freedCountDayKey = try container.decodeIfPresent(String.self, forKey: .freedCountDayKey) ?? ""
        self.settings = try container.decodeIfPresent(AppSettings.self, forKey: .settings) ?? AppSettings()
        self.activeFocusSessionId = try container.decodeIfPresent(String.self, forKey: .activeFocusSessionId)
        self.returnStack = try container.decodeIfPresent(ReturnBreadcrumbStack.self, forKey: .returnStack) ?? ReturnBreadcrumbStack()
    }
}
