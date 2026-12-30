import AppKit
import BrownieCore
import Foundation
import Observation

@MainActor
@Observable
final class SessionStore {
    static let globalScope = "global"

    var sessions: [SessionRecord] = []
    var notes: [StickyNote] = []
    var freedTodayCount: Int = 0
    var settings: AppSettings = AppSettings()
    var expandedId: String? = nil
    var showingSettings: Bool = false
    var pokeBubbles: [String: String] = [:]
    var squishedIds: Set<String> = []
    var activeFocusSessionId: String? = nil
    var returnStack: ReturnBreadcrumbStack = ReturnBreadcrumbStack()
    var statusMessage: String? = nil
    var editingTitleSessionId: String? = nil
    var draftTitle: String = ""
    var freeingStartedAt: [String: Date] = [:]

    private(set) var isAntigravityHookInstalled: Bool = false
    private(set) var isCodexHookInstalled: Bool = false
    private(set) var isRemoteBridgeListening: Bool = false
    private(set) var isRemoteExtensionConnected: Bool = false
    private(set) var desktopSyncState: AntigravityDesktopSyncState = .disabled
    private(set) var updateState: UpdateState = .idle
    private(set) var dismissedUpdateBuild: Int? = nil
    private(set) var now: Date = Date()

    var remoteBridgePort: Int { httpBridge.config.port }
    var remoteBridgeToken: String { httpBridge.config.token }
    var currentVersionInfo: AppVersionInfo { updater.currentVersion }
    var availableUpdateManifest: UpdateManifest? {
        if case .available(let manifest) = updateState {
            return manifest
        }
        return nil
    }
    var visibleAvailableUpdate: UpdateManifest? {
        guard let manifest = availableUpdateManifest,
              dismissedUpdateBuild != manifest.build else {
            return nil
        }
        return manifest
    }
    var isUpdating: Bool {
        switch updateState {
        case .downloading, .installing:
            return true
        default:
            return false
        }
    }

    @ObservationIgnored
    private let socketServer: SocketServer
    @ObservationIgnored
    private let httpBridge: LocalHTTPBridge
    @ObservationIgnored
    private let desktopObserver = AntigravityDesktopObserver()
    @ObservationIgnored
    private let updater = AppUpdater()
    @ObservationIgnored
    private let audio: AudioManager
    @ObservationIgnored
    private let notifications: NotificationManager
    @ObservationIgnored
    private let stateFileURL: URL
    @ObservationIgnored
    private let persistenceQueue = DispatchQueue(label: "com.brownie.state.persistence", qos: .utility)

    @ObservationIgnored
    private var isStarted: Bool = false
    @ObservationIgnored
    private var tickTimer: Timer?
    @ObservationIgnored
    private var updateCheckTimer: Timer?
    @ObservationIgnored
    private var freedCountDayKey: String = ""
    @ObservationIgnored
    private var lastReturnReminderBySession: [String: Date] = [:]
    @ObservationIgnored
    private var toastToken: UInt64 = 0
    @ObservationIgnored
    private var bubbleTokens: [String: UInt64] = [:]
    @ObservationIgnored
    private var squishTokens: [String: UInt64] = [:]
    @ObservationIgnored
    private var freeingTokens: [String: UInt64] = [:]
    @ObservationIgnored
    private var pokeLineCursor: [String: Int] = [:]
    @ObservationIgnored
    private var testEventCounter: Int = 0
    @ObservationIgnored
    private var trackedDesktopSessionIds: Set<String> = []
    @ObservationIgnored
    private var desktopIdleStreakBySessionId: [String: Int] = [:]
    @ObservationIgnored
    private var desktopCanonicalTitles: [String: String] = [:]
    @ObservationIgnored
    private let titleResolver = ConversationTitleResolver()
    @ObservationIgnored
    private var titleRefreshTickCounter: Int = 0
    @ObservationIgnored
    private var isTitleRefreshInFlight: Bool = false
    @ObservationIgnored
    private var lastTitleLookupAtBySession: [String: Date] = [:]
    @ObservationIgnored
    private var antigravityIdleStreakBySessionId: [String: Int] = [:]
    @ObservationIgnored
    private var isCodexSyncInFlight: Bool = false
    @ObservationIgnored
    private var codexIdleStreakBySessionId: [String: Int] = [:]
    @ObservationIgnored
    private var isAntigravitySyncInFlight: Bool = false
    @ObservationIgnored
    private var ignoredSessionIds: Set<String> = []

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let pokeLinesByStatus: [AgentStatus: [String]] = [
        .running: ["别戳，在跑单测！", "敲键盘冒烟中…", "马上了马上了！", "代码正在努力生长"],
        .waiting: ["老板点允许！", "卡在审批这儿啦！", "救命，等拍板呢"],
        .done: ["赏只袜子呗 🧦", "Diff 卷轴呈上！", "大功告成求放生"],
        .error: ["哎哟报错了！", "快来看看报错信息", "我有点头晕…"],
        .freeing: ["Free!! 🎉", "我自由啦！！"],
        .ended: ["呼呼大睡中…", "zZz…", "再戳就要加班啦"]
    ]

    init(
        socketServer: SocketServer = SocketServer(),
        audio: AudioManager? = nil,
        notifications: NotificationManager? = nil,
        stateFileURL: URL? = nil
    ) {
        let resolvedStateFileURL = stateFileURL ?? Self.defaultStateFileURL()
        let loadedState = Self.readState(from: resolvedStateFileURL)
        let preferredPort = loadedState?.settings.remoteBridgePort ?? AppSettings().remoteBridgePort
        let bridgeConfig = BridgeConfig.loadOrCreate(preferredPort: preferredPort)

        self.socketServer = socketServer
        self.httpBridge = LocalHTTPBridge(config: bridgeConfig)
        self.audio = audio ?? AudioManager()
        self.notifications = notifications ?? NotificationManager()
        self.stateFileURL = resolvedStateFileURL
        self.freedCountDayKey = Self.currentDayKey()

        self.notifications.onOpenSession = { [weak self] sessionId, isReturn in
            guard let self else { return }
            if isReturn {
                self.openReturnedSession(sessionId)
            } else {
                self.focusSession(sessionId)
            }
        }

        self.httpBridge.onStateChange = { [weak self] listening, _, extensionConnected in
            guard let self else { return }
            self.isRemoteBridgeListening = listening
            self.isRemoteExtensionConnected = extensionConnected
        }
        self.httpBridge.onEvent = { [weak self] event in
            self?.handle(event)
        }
        self.httpBridge.onSnapshot = { [weak self] events, clientApp in
            self?.ingestRemoteSnapshot(events, clientApp: clientApp)
        }
        self.desktopObserver.onPoll = { [weak self] output in
            self?.handleDesktopPoll(output)
        }

        applyLoadedState(loadedState)
        refreshHookStatus()
    }

    // MARK: - Computed Properties

    var activeSessions: [SessionRecord] {
        sessions
            .filter { !$0.isArchived }
            .sorted { lhs, rhs in
                let lhsRank = Self.displaySortRank(for: lhs.status)
                let rhsRank = Self.displaySortRank(for: rhs.status)
                if lhsRank != rhsRank {
                    return lhsRank < rhsRank
                }
                if lhs.lastEventAt != rhs.lastEventAt {
                    return lhs.lastEventAt > rhs.lastEventAt
                }
                return lhs.id < rhs.id
            }
    }

    var leadSession: SessionRecord? {
        let nonArchived = sessions.filter { !$0.isArchived }
        let priorityOrder: [AgentStatus] = [.waiting, .running, .done, .error]
        for targetStatus in priorityOrder {
            if let match = nonArchived
                .filter({ $0.status == targetStatus })
                .max(by: { $0.lastEventAt < $1.lastEventAt }) {
                return match
            }
        }
        return nil
    }

    var waitingCount: Int {
        activeSessions.filter { $0.status == .waiting }.count
    }

    var runningCount: Int {
        activeSessions.filter { $0.status == .running }.count
    }

    var doneCount: Int {
        activeSessions.filter { $0.status == .done }.count
    }

    var errorCount: Int {
        activeSessions.filter { $0.status == .error }.count
    }

    var globalOpenNotesCount: Int {
        notes.filter { $0.scope == Self.globalScope && !$0.isDone }.count
    }

    var topReturnSession: SessionRecord? {
        let byId = Dictionary(
            uniqueKeysWithValues: sessions
                .filter { !$0.isArchived && $0.status != .freeing }
                .map { ($0.id, $0) }
        )
        for id in returnStack.items.reversed() {
            if let session = byId[id] {
                return session
            }
        }
        return nil
    }

    var isBgmPlaying: Bool {
        audio.isBgmPlaying
    }

    // MARK: - Lifecycle

    func start() {
        guard !isStarted else { return }
        isStarted = true

        ensureTodayDayKey()
        refreshHookStatus()
        notifications.requestAuthorizationIfNeeded()

        audio.isSfxEnabled = settings.sfxEnabled
        audio.setLullabyMode(activeSessions.isEmpty)
        if settings.bgmEnabled {
            audio.startBgm(mode: settings.bgmMode, localBookmarkData: settings.localOSTBookmarkData)
        }

        socketServer.start { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handle(event)
            }
        }

        if settings.remoteBridgeEnabled {
            httpBridge.start()
        }

        if settings.antigravityDesktopSyncEnabled {
            desktopObserver.start()
        }

        refreshActiveConversationTitles(force: true)
        refreshCodexLocalSessions()
        refreshAntigravityLocalSessions()

        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self, self.isStarted else { return }
            self.checkForUpdates(manual: false)
        }

        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.onTick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer

        let updateTimer = Timer(timeInterval: 21_600, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkForUpdates(manual: false)
            }
        }
        RunLoop.main.add(updateTimer, forMode: .common)
        updateCheckTimer = updateTimer
    }

    func stop() {
        isStarted = false
        tickTimer?.invalidate()
        tickTimer = nil
        updateCheckTimer?.invalidate()
        updateCheckTimer = nil
        socketServer.stop()
        httpBridge.stop()
        desktopObserver.stop()
        audio.stopBgm()
        persistStateSynchronously()
    }

    // MARK: - Hook Event Ingestion

    func handle(_ event: HookEvent) {
        ingestEvent(event, ignoreEnabledToggle: false)
    }

    func ingestRemoteSnapshot(_ events: [HookEvent], clientApp: String?) {
        for event in events {
            ingestEvent(event, ignoreEnabledToggle: false)
        }
    }

    private func ingestEvent(_ event: HookEvent, ignoreEnabledToggle: Bool) {
        var needsPersist = false

        if event.source == .codex && event.eventName != "LocalSync" && !settings.codexHasReceivedEvent && !ignoreEnabledToggle {
            settings.codexHasReceivedEvent = true
            needsPersist = true
        }

        if !ignoreEnabledToggle {
            if event.source == .codex && !settings.codexEnabled {
                if needsPersist { persistState() }
                return
            }
            if event.source == .antigravity && !settings.antigravityEnabled {
                if needsPersist { persistState() }
                return
            }
        }

        if event.source == .codex
            && (ConversationTitleResolver.isCodexInternalMemoryCwd(event.cwd)
                || ConversationTitleResolver.isCodexInternalPrompt(event.promptText)
                || ConversationTitleResolver.isCodexInternalPrompt(event.conversationTitle)) {
            purgeIgnoredSessions([event.sessionId], forcePersist: needsPersist)
            return
        }

        if ignoredSessionIds.contains(event.sessionId) {
            if needsPersist { persistState() }
            return
        }

        if BrownieIgnoreTag.matches(event.promptText, stripBootstrap: true)
            || BrownieIgnoreTag.matches(event.conversationTitle, stripBootstrap: false) {
            purgeIgnoredSessions([event.sessionId], forcePersist: needsPersist)
            return
        }

        antigravityIdleStreakBySessionId.removeValue(forKey: event.sessionId)
        codexIdleStreakBySessionId.removeValue(forKey: event.sessionId)

        let existingIndex = sessions.firstIndex(where: { $0.id == event.sessionId })
        var previousStatus: AgentStatus?
        let updatedRecord: SessionRecord

        if let index = existingIndex {
            var record = sessions[index]
            previousStatus = record.status

            if !record.isArchived && record.status == .freeing && !event.shouldUpdateTitle {
                if needsPersist { persistState() }
                return
            }

            if record.isArchived {
                if event.status == .ended {
                    if needsPersist { persistState() }
                    return
                }
                record.isArchived = false
                record.startedAt = event.timestamp
                record.endedAt = nil
                record.diffFiles = []
                record.totalAdded = 0
                record.totalDeleted = 0
                record.pendingCommand = nil
                previousStatus = nil
            } else if event.shouldUpdateTitle && (record.status == .done || record.status == .error || record.status == .ended || record.status == .freeing) {
                if record.status == .freeing {
                    _ = nextToken(&freeingTokens, for: event.sessionId)
                    pokeBubbles.removeValue(forKey: event.sessionId)
                    freeingStartedAt.removeValue(forKey: event.sessionId)
                }
                record.startedAt = event.timestamp
                record.endedAt = nil
                record.diffFiles = []
                record.totalAdded = 0
                record.totalDeleted = 0
                record.pendingCommand = nil
            }

            record.source = event.source
            if let cwd = event.cwd, !cwd.isEmpty {
                record.cwd = cwd
            }
            if let clientApp = event.clientApp, !clientApp.isEmpty {
                record.targetApp = clientApp
            }
            if let deepLinkURL = event.deepLinkURL, !deepLinkURL.isEmpty {
                record.deepLinkURL = deepLinkURL
            }
            if let transcriptPath = event.transcriptPath, !transcriptPath.isEmpty {
                record.transcriptPath = transcriptPath
            }
            record.isRemote = record.isRemote || event.isRemote
            record.lastEventAt = event.timestamp

            if !record.isTitleCustom && record.titleSource != .custom {
                if let canonicalTitle = TaskTitleExtractor.cleanConversationTitle(event.conversationTitle) {
                    record.title = canonicalTitle
                    record.titleSource = .canonical
                } else if record.titleSource == .fallback {
                    if let promptTitle = TaskTitleExtractor.extractFromPromptOnly(event.promptText, maxLength: 40) {
                        record.title = promptTitle
                        record.titleSource = .prompt
                    } else if record.title == TaskTitleExtractor.defaultFallbackTitle,
                              let cwd = record.cwd, !cwd.isEmpty {
                        record.title = TaskTitleExtractor.extract(prompt: nil, cwd: cwd, maxLength: 40)
                    }
                }
            }

            record.status = event.status
            switch event.status {
            case .waiting:
                record.pendingCommand = event.pendingCommand ?? event.summary ?? record.pendingCommand
                record.endedAt = nil
            case .running:
                record.pendingCommand = nil
                record.endedAt = nil
            case .done, .ended:
                record.pendingCommand = nil
                record.endedAt = event.timestamp
            case .error:
                record.pendingCommand = event.summary ?? event.pendingCommand ?? record.pendingCommand
                record.endedAt = event.timestamp
            case .freeing:
                record.pendingCommand = nil
            }

            sessions[index] = record
            updatedRecord = record
        } else {
            if event.status == .ended {
                if needsPersist { persistState() }
                return
            }

            let initialPending: String?
            switch event.status {
            case .waiting:
                initialPending = event.pendingCommand ?? event.summary
            case .error:
                initialPending = event.summary ?? event.pendingCommand
            default:
                initialPending = nil
            }

            let initialTitle: String
            let initialSource: TitleSource
            if let canonicalTitle = TaskTitleExtractor.cleanConversationTitle(event.conversationTitle) {
                initialTitle = canonicalTitle
                initialSource = .canonical
            } else if let promptTitle = TaskTitleExtractor.extractFromPromptOnly(event.promptText, maxLength: 40) {
                initialTitle = promptTitle
                initialSource = .prompt
            } else {
                initialTitle = TaskTitleExtractor.extract(prompt: nil, cwd: event.cwd, maxLength: 40)
                initialSource = .fallback
            }

            let newRecord = SessionRecord(
                id: event.sessionId,
                source: event.source,
                title: initialTitle,
                isTitleCustom: false,
                cwd: event.cwd,
                targetApp: event.clientApp,
                status: event.status,
                startedAt: event.timestamp,
                lastEventAt: event.timestamp,
                endedAt: (event.status == .done || event.status == .error) ? event.timestamp : nil,
                pendingCommand: initialPending,
                diffFiles: [],
                totalAdded: 0,
                totalDeleted: 0,
                isArchived: false,
                deepLinkURL: event.deepLinkURL,
                isRemote: event.isRemote,
                titleSource: initialSource,
                transcriptPath: event.transcriptPath
            )
            sessions.append(newRecord)
            updatedRecord = newRecord
        }

        if previousStatus != event.status {
            handleStatusTransition(to: event.status, record: updatedRecord)
        }

        // Return Stack auto-remind triggers when finishing work in the interrupting session.
        if event.sessionId == activeFocusSessionId {
            let approvedFromWaiting = (previousStatus == .waiting && event.status == .running)
            let startedNewTurn = event.shouldUpdateTitle
            if approvedFromWaiting || startedNewTurn {
                triggerReturnReminderIfNeeded(leavingSessionId: event.sessionId)
            }
        }

        pruneReturnStack()
        audio.setLullabyMode(activeSessions.isEmpty)
        persistState()

        if !updatedRecord.isTitleCustom
            && updatedRecord.titleSource != .custom
            && !updatedRecord.isRemote
            && !updatedRecord.id.hasPrefix("demo-") {
            let shouldForce = (existingIndex == nil)
                || event.shouldUpdateTitle
                || event.status == .done
                || updatedRecord.titleSource == .fallback
            scheduleTitleResolution(for: updatedRecord, force: shouldForce)
        }
    }

    private func handleStatusTransition(to status: AgentStatus, record: SessionRecord) {
        switch status {
        case .waiting:
            audio.playSfx(.bell)
            notifications.notifyWaiting(session: record)

        case .done:
            audio.playSfx(.loot)
            if let cwd = record.cwd, !cwd.isEmpty {
                let sessionId = record.id
                Task { @MainActor [weak self] in
                    let stats = await GitDiffInspector.inspect(cwd: cwd)
                    guard let self else { return }
                    guard let index = self.sessions.firstIndex(where: { $0.id == sessionId }),
                          !self.sessions[index].isArchived,
                          self.sessions[index].status == .done else {
                        return
                    }
                    self.sessions[index].diffFiles = stats.files
                    self.sessions[index].totalAdded = stats.totalAdded
                    self.sessions[index].totalDeleted = stats.totalDeleted
                    self.persistState()
                    self.notifications.notifyDone(
                        session: self.sessions[index],
                        minSeconds: self.settings.doneNotificationMinSeconds
                    )
                }
            } else {
                notifications.notifyDone(session: record, minSeconds: settings.doneNotificationMinSeconds)
            }

        case .error:
            audio.playSfx(.bell)
            notifications.notifyError(session: record)
            if let cwd = record.cwd, !cwd.isEmpty {
                let sessionId = record.id
                Task { @MainActor [weak self] in
                    let stats = await GitDiffInspector.inspect(cwd: cwd)
                    guard let self else { return }
                    guard let index = self.sessions.firstIndex(where: { $0.id == sessionId }),
                          !self.sessions[index].isArchived,
                          self.sessions[index].status == .error else {
                        return
                    }
                    self.sessions[index].diffFiles = stats.files
                    self.sessions[index].totalAdded = stats.totalAdded
                    self.sessions[index].totalDeleted = stats.totalDeleted
                    self.persistState()
                }
            }

        case .running, .ended, .freeing:
            break
        }
    }

    // MARK: - Antigravity Desktop Sync

    private func handleDesktopPoll(_ output: AntigravityDesktopPollOutput) {
        desktopSyncState = output.state
        guard settings.antigravityDesktopSyncEnabled,
              settings.antigravityEnabled,
              let result = output.result else {
            return
        }

        let localHookSessions = sessions.filter {
            !$0.isArchived && $0.source == .antigravity && !$0.isRemote
        }
        var seenDesktopIds = Set<String>()

        for conv in result.conversations {
            if ignoredSessionIds.contains(conv.sessionId)
                || BrownieIgnoreTag.matches(conv.title, stripBootstrap: false) {
                purgeIgnoredSessions([conv.sessionId])
                continue
            }

            let normConvTitle = DesktopSidebarParser.normalizeTitleForMatching(conv.title)
            if let localMatch = localHookSessions.first(where: { local in
                local.id == conv.sessionId ||
                (!normConvTitle.isEmpty && DesktopSidebarParser.normalizeTitleForMatching(local.title) == normConvTitle)
            }) {
                desktopCanonicalTitles[localMatch.id] = conv.title
                if let idx = sessions.firstIndex(where: { $0.id == localMatch.id }),
                   !sessions[idx].isArchived,
                   sessions[idx].status != .freeing {
                    var didChange = false
                    var becameWaiting = false

                    if let canonicalTitle = TaskTitleExtractor.cleanConversationTitle(conv.title),
                       !sessions[idx].isTitleCustom,
                       sessions[idx].titleSource != .custom,
                       (sessions[idx].titleSource != .canonical || sessions[idx].title != canonicalTitle) {
                        sessions[idx].title = canonicalTitle
                        sessions[idx].titleSource = .canonical
                        didChange = true
                    }

                    if conv.status == .waiting && sessions[idx].status != .waiting {
                        sessions[idx].status = .waiting
                        sessions[idx].endedAt = nil
                        sessions[idx].pendingCommand = conv.pendingCommand ?? sessions[idx].pendingCommand ?? "等待确认 / 授权"
                        sessions[idx].lastEventAt = output.timestamp
                        didChange = true
                        becameWaiting = true
                    } else if sessions[idx].status == .waiting
                                && conv.status == .running
                                && output.timestamp.timeIntervalSince(sessions[idx].lastEventAt) >= 4.0 {
                        sessions[idx].status = .running
                        sessions[idx].pendingCommand = nil
                        sessions[idx].lastEventAt = output.timestamp
                        didChange = true
                    }

                    if didChange {
                        persistState()
                    }
                    if becameWaiting {
                        audio.setLullabyMode(activeSessions.isEmpty)
                        handleStatusTransition(to: .waiting, record: sessions[idx])
                    }
                }
                continue
            }

            seenDesktopIds.insert(conv.sessionId)
            desktopCanonicalTitles[conv.sessionId] = conv.title

            let existing = sessions.first(where: { $0.id == conv.sessionId })

            if conv.shouldSurface {
                desktopIdleStreakBySessionId[conv.sessionId] = 0

                // Keep user-freed archived sessions archived when they are merely unread/done.
                if let existing, existing.isArchived, conv.status == .done {
                    continue
                }

                trackedDesktopSessionIds.insert(conv.sessionId)

                let extractedTitle = TaskTitleExtractor.cleanConversationTitle(conv.title)
                    ?? TaskTitleExtractor.extract(prompt: conv.title, cwd: nil, maxLength: 40)
                let isNewOrUnarchiving = (existing == nil || existing?.isArchived == true)
                let statusChanged = existing?.status != conv.status
                let desiredPending: String? = (conv.status == .waiting) ? conv.pendingCommand : existing?.pendingCommand
                let pendingChanged = (conv.status == .waiting && desiredPending != existing?.pendingCommand)
                let titleChanged = existing.map { !$0.isTitleCustom && $0.titleSource != .custom && ($0.titleSource != .canonical || $0.title != extractedTitle) } ?? false

                if isNewOrUnarchiving || statusChanged || pendingChanged || titleChanged {
                    let event = HookEvent(
                        source: .antigravity,
                        eventName: "DesktopSync",
                        sessionId: conv.sessionId,
                        cwd: existing?.cwd,
                        promptText: conv.title,
                        pendingCommand: conv.status == .waiting ? conv.pendingCommand : nil,
                        summary: nil,
                        status: conv.status,
                        timestamp: output.timestamp,
                        shouldUpdateTitle: isNewOrUnarchiving || titleChanged,
                        clientApp: "Antigravity",
                        deepLinkURL: conv.deepLinkURL ?? existing?.deepLinkURL,
                        isRemote: conv.isRemote,
                        conversationTitle: conv.title
                    )
                    ingestEvent(event, ignoreEnabledToggle: false)
                }
            } else if trackedDesktopSessionIds.contains(conv.sessionId),
                      let existing,
                      !existing.isArchived,
                      (existing.status == .running || existing.status == .waiting) {
                let streak = desktopIdleStreakBySessionId[conv.sessionId, default: 0] + 1
                if streak >= 2 {
                    desktopIdleStreakBySessionId.removeValue(forKey: conv.sessionId)
                    let event = HookEvent(
                        source: .antigravity,
                        eventName: "DesktopSync",
                        sessionId: conv.sessionId,
                        cwd: existing.cwd,
                        promptText: nil,
                        pendingCommand: nil,
                        summary: nil,
                        status: .done,
                        timestamp: output.timestamp,
                        shouldUpdateTitle: false,
                        clientApp: "Antigravity",
                        deepLinkURL: conv.deepLinkURL ?? existing.deepLinkURL,
                        isRemote: existing.isRemote
                    )
                    ingestEvent(event, ignoreEnabledToggle: false)
                } else {
                    desktopIdleStreakBySessionId[conv.sessionId] = streak
                }
            }
        }

        if result.sidebarNodeCount > 0 {
            for trackedId in trackedDesktopSessionIds where !seenDesktopIds.contains(trackedId) {
                guard let existing = sessions.first(where: { $0.id == trackedId }),
                      !existing.isArchived,
                      (existing.status == .running || existing.status == .waiting) else {
                    desktopIdleStreakBySessionId.removeValue(forKey: trackedId)
                    continue
                }
                let streak = desktopIdleStreakBySessionId[trackedId, default: 0] + 1
                if streak >= 2 {
                    desktopIdleStreakBySessionId.removeValue(forKey: trackedId)
                    let event = HookEvent(
                        source: .antigravity,
                        eventName: "DesktopSync",
                        sessionId: trackedId,
                        cwd: existing.cwd,
                        promptText: nil,
                        pendingCommand: nil,
                        summary: nil,
                        status: .done,
                        timestamp: output.timestamp,
                        shouldUpdateTitle: false,
                        clientApp: "Antigravity",
                        deepLinkURL: existing.deepLinkURL,
                        isRemote: existing.isRemote
                    )
                    ingestEvent(event, ignoreEnabledToggle: false)
                } else {
                    desktopIdleStreakBySessionId[trackedId] = streak
                }
            }
        }
    }

    // MARK: - Focus & Return Stack Actions

    func focusSession(_ sessionId: String) {
        guard let session = sessions.first(where: { $0.id == sessionId && !$0.isArchived && $0.status != .freeing }) else {
            return
        }

        returnStack.recordInterruption(
            previousFocusId: activeFocusSessionId,
            jumpingTo: sessionId,
            activeSessionIds: activeSelectableSessionIds()
        )
        activeFocusSessionId = sessionId
        _ = focusTarget(for: session)
        persistState()
    }

    private func focusTarget(for session: SessionRecord) -> WindowFocuser.FocusOutcome {
        if session.isRemote,
           let url = session.deepLinkURL,
           !url.isEmpty,
           (url.lowercased().hasPrefix("http://") || url.lowercased().hasPrefix("https://")),
           httpBridge.isExtensionRecentlyActive() {
            httpBridge.enqueueFocus(url: url)
            return WindowFocuser.focus(
                targetApp: session.targetApp ?? "Google Chrome",
                source: session.source,
                cwd: nil
            )
        }

        if session.source == .antigravity {
            let outcome = WindowFocuser.focus(
                targetApp: "Antigravity",
                source: .antigravity,
                cwd: session.cwd
            )
            if settings.antigravityDesktopSyncEnabled && AntigravityDesktopObserver.isAccessibilityTrusted() {
                let targetTitle = desktopCanonicalTitles[session.id] ?? session.title
                desktopObserver.focusConversation(sessionId: session.id, title: targetTitle) { [weak self] matched in
                    if matched {
                        self?.showToast("已直达 Antigravity 对应对话")
                    } else {
                        self?.showToast("已切到 Antigravity（右键可复制标题 ⌘K 定位）")
                    }
                }
            } else {
                showToast("已切到 Antigravity（右键可复制标题 ⌘K 定位）")
            }
            return outcome
        }

        return WindowFocuser.focus(session: session)
    }

    func copySessionTitle(_ sessionId: String) {
        guard let session = sessions.first(where: { $0.id == sessionId }) else {
            return
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(session.title, forType: .string)
        audio.playSfx(.tack)
        showToast("已复制标题 · 在 App 按 ⌘K 粘贴即可定位")
    }

    func bookmarkAsHalfRead(_ sessionId: String) {
        guard sessions.contains(where: { $0.id == sessionId && !$0.isArchived && $0.status != .freeing }) else {
            return
        }

        if returnStack.items.contains(sessionId) {
            returnStack.remove(sessionId)
            showToast("已取消未看完标记")
        } else {
            returnStack.push(sessionId)
            if activeFocusSessionId == sessionId {
                activeFocusSessionId = nil
            }
            showToast("已夹书签 · 稍后提醒回来")
        }
        persistState()
    }

    func returnToPreviousSession() {
        let validIds = activeSelectableSessionIds()
        while let candidateId = returnStack.pop() {
            if validIds.contains(candidateId),
               let session = sessions.first(where: { $0.id == candidateId && !$0.isArchived }) {
                activeFocusSessionId = session.id
                audio.playSfx(.poke)
                _ = focusTarget(for: session)
                persistState()
                return
            }
        }
        persistState()
    }

    func dismissReturnTop() {
        if let top = topReturnSession {
            returnStack.remove(top.id)
        } else {
            returnStack.pop()
        }
        pruneReturnStack()
        persistState()
    }

    func isBookmarked(_ sessionId: String) -> Bool {
        returnStack.items.contains(sessionId)
    }

    // MARK: - Session Interaction Actions

    func poke(_ sessionId: String) {
        guard let session = sessions.first(where: { $0.id == sessionId }) else { return }

        audio.playSfx(.poke)

        let lines = Self.pokeLinesByStatus[session.status] ?? ["嗨！"]
        let cursor = pokeLineCursor[sessionId, default: 0]
        let line = lines[cursor % lines.count]
        pokeLineCursor[sessionId] = cursor &+ 1

        squishedIds.insert(sessionId)
        let squishToken = nextToken(&squishTokens, for: sessionId)
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 260_000_000)
            guard let self, self.squishTokens[sessionId] == squishToken else { return }
            self.squishedIds.remove(sessionId)
        }

        pokeBubbles[sessionId] = line
        let bubbleToken = nextToken(&bubbleTokens, for: sessionId)
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            guard let self, self.bubbleTokens[sessionId] == bubbleToken else { return }
            self.pokeBubbles.removeValue(forKey: sessionId)
        }
    }

    func giveSock(_ sessionId: String) {
        guard let index = sessions.firstIndex(where: {
            $0.id == sessionId && !$0.isArchived && $0.status != .freeing
        }) else {
            return
        }

        audio.playSfx(.sock)
        sessions[index].status = .freeing
        sessions[index].pendingCommand = nil
        freeingStartedAt[sessionId] = Date()

        pokeBubbles[sessionId] = "Free!! 🎉"
        _ = nextToken(&bubbleTokens, for: sessionId)

        if editingTitleSessionId == sessionId {
            editingTitleSessionId = nil
            draftTitle = ""
        }
        if expandedId == sessionId {
            expandedId = nil
        }
        if activeFocusSessionId == sessionId {
            activeFocusSessionId = nil
        }
        returnStack.remove(sessionId)
        persistState()

        let token = nextToken(&freeingTokens, for: sessionId)
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard let self, self.freeingTokens[sessionId] == token else { return }

            if let currentIndex = self.sessions.firstIndex(where: { $0.id == sessionId }) {
                self.sessions[currentIndex].isArchived = true
                self.sessions[currentIndex].status = .ended
                self.sessions[currentIndex].endedAt = Date()
            }
            self.returnStack.remove(sessionId)
            if self.activeFocusSessionId == sessionId {
                self.activeFocusSessionId = nil
            }
            self.pokeBubbles.removeValue(forKey: sessionId)
            self.squishedIds.remove(sessionId)
            self.freeingStartedAt.removeValue(forKey: sessionId)

            self.ensureTodayDayKey()
            self.freedTodayCount += 1
            self.audio.setLullabyMode(self.activeSessions.isEmpty)
            self.persistState()

            // Trigger #3: remind user to return after freeing an interrupting session.
            self.triggerReturnReminderIfNeeded(leavingSessionId: sessionId)
        }
    }

    func approveLocally(_ sessionId: String) {
        guard let index = sessions.firstIndex(where: {
            $0.id == sessionId && !$0.isArchived && $0.status == .waiting
        }) else {
            return
        }

        sessions[index].status = .running
        sessions[index].pendingCommand = nil
        sessions[index].lastEventAt = Date()
        audio.playSfx(.poke)
        triggerReturnReminderIfNeeded(leavingSessionId: sessionId)
        persistState()
    }

    func renameSession(_ sessionId: String, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = sessions.firstIndex(where: { $0.id == sessionId }) else {
            return
        }
        sessions[index].title = trimmed
        sessions[index].isTitleCustom = true
        sessions[index].titleSource = .custom
        persistState()
    }

    func toggleExpand(_ id: String) {
        expandedId = (expandedId == id) ? nil : id
    }

    // MARK: - Sticky Notes

    func openNotes(for scope: String) -> [StickyNote] {
        notes
            .filter { $0.scope == scope && !$0.isDone }
            .sorted { $0.createdAt < $1.createdAt }
    }

    func allNotes(for scope: String) -> [StickyNote] {
        notes
            .filter { $0.scope == scope }
            .sorted { lhs, rhs in
                if lhs.isDone != rhs.isDone {
                    return !lhs.isDone && rhs.isDone
                }
                return lhs.createdAt < rhs.createdAt
            }
    }

    func addNote(scope: String, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        notes.append(StickyNote(scope: scope, text: trimmed))
        audio.playSfx(.tack)
        persistState()
        showToast("已贴上便签 📌")
    }

    func toggleNote(_ id: UUID) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].isDone.toggle()
        audio.playSfx(.tack)
        persistState()
    }

    func deleteNote(_ id: UUID) {
        let before = notes.count
        notes.removeAll { $0.id == id }
        if notes.count != before {
            persistState()
        }
    }

    @discardableResult
    func copyPromptForSession(_ sessionId: String) -> Int {
        let open = openNotes(for: sessionId)
        guard !open.isEmpty else {
            showToast("暂无未完成便签")
            return 0
        }

        let content = open.enumerated().map { index, note in
            "\(index + 1). \(note.text)"
        }.joined(separator: "\n")

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(content, forType: .string)

        showToast("已复制 \(open.count) 条便签")
        return open.count
    }

    // MARK: - Audio & Settings Controls

    func toggleFloatingPinned() {
        settings.isFloatingPinned.toggle()
        if !settings.isFloatingPinned {
            settings.isMiniCollapsed = false
        }
        showToast(settings.isFloatingPinned ? "已悬浮置顶 · 跨 App 显示" : "已取消置顶 · 点击外部自动收起")
        persistState()
    }

    func toggleMiniCollapsed() {
        settings.isMiniCollapsed.toggle()
        if settings.isMiniCollapsed && !settings.isFloatingPinned {
            settings.isFloatingPinned = true
        }
        persistState()
    }

    func updateFloatingOrigin(x: Double, y: Double) {
        settings.floatingWindowX = x
        settings.floatingWindowY = y
        persistState()
    }

    func updateFloatingFrame(x: Double, y: Double, width: Double, height: Double) {
        settings.floatingWindowX = x
        settings.floatingWindowY = y
        settings.floatingWindowWidth = width
        settings.floatingWindowHeight = height
        persistState()
    }

    func clearFloatingOrigin() {
        settings.floatingWindowX = nil
        settings.floatingWindowY = nil
        settings.floatingWindowWidth = nil
        settings.floatingWindowHeight = nil
        persistState()
    }

    func toggleBgm() {
        settings.bgmEnabled.toggle()
        if settings.bgmEnabled {
            audio.setLullabyMode(activeSessions.isEmpty)
            audio.startBgm(mode: settings.bgmMode, localBookmarkData: settings.localOSTBookmarkData)
            showToast(settings.bgmMode == .localFolder ? "已开启本地 OST" : "已开启田园像素 BGM")
        } else {
            audio.stopBgm()
            showToast("背景音乐已静音")
        }
        persistState()
    }

    func toggleSfx() {
        settings.sfxEnabled.toggle()
        audio.isSfxEnabled = settings.sfxEnabled
        if settings.sfxEnabled {
            audio.playSfx(.tack)
        }
        persistState()
    }

    func toggleBgmMode() {
        settings.bgmMode = (settings.bgmMode == .builtin) ? .localFolder : .builtin
        if settings.bgmEnabled {
            audio.startBgm(mode: settings.bgmMode, localBookmarkData: settings.localOSTBookmarkData)
        }
        if settings.bgmMode == .localFolder && settings.localOSTBookmarkData == nil {
            showToast("请选择本地 OST 目录")
        }
        persistState()
    }

    func chooseLocalOSTFolder() {
        guard let picked = audio.pickLocalOSTFolder() else { return }
        settings.localOSTPath = picked.path
        settings.localOSTBookmarkData = picked.bookmarkData
        settings.bgmMode = .localFolder
        if settings.bgmEnabled {
            audio.startBgm(mode: .localFolder, localBookmarkData: picked.bookmarkData)
        }
        showToast("已绑定本地 OST 目录")
        persistState()
    }

    func setAntigravityEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try HookConfigInstaller.installAntigravity()
                settings.antigravityEnabled = true
                showToast("已接入 Antigravity hooks")
            } else {
                try HookConfigInstaller.uninstallAntigravity()
                settings.antigravityEnabled = false
                showToast("已断开 Antigravity hooks")
            }
        } catch {
            showToast("Antigravity 配置失败：\(error.localizedDescription)")
        }
        refreshHookStatus()
        persistState()
        if enabled {
            refreshAntigravityLocalSessions()
        }
    }

    func setCodexEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try HookConfigInstaller.installCodex()
                settings.codexEnabled = true
                showToast(
                    settings.codexHasReceivedEvent
                        ? "已接入 Codex hooks"
                        : "已写入 Codex hooks · 待 /hooks Trust"
                )
            } else {
                try HookConfigInstaller.uninstallCodex()
                settings.codexEnabled = false
                showToast("已断开 Codex hooks")
            }
        } catch {
            showToast("Codex 配置失败：\(error.localizedDescription)")
        }
        refreshHookStatus()
        persistState()
        if enabled {
            refreshCodexLocalSessions()
        }
    }

    func refreshHookStatus() {
        isAntigravityHookInstalled = HookConfigInstaller.isAntigravityInstalled()
        isCodexHookInstalled = HookConfigInstaller.isCodexInstalled()
    }

    func openCodexConfigFile() {
        let configURL = HookConfigInstaller.codexConfigURL
        if FileManager.default.fileExists(atPath: configURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([configURL])
        } else {
            showToast("尚未写入 ~/.codex/hooks.json，请先打开开关")
        }
    }

    func openCodexTrustInTerminal() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString("codex --no-daemon", forType: .string)
        audio.playSfx(.tack)
        WindowFocuser.focus(targetApp: "Terminal", source: .codex, cwd: nil)
        showToast("已复制 codex --no-daemon · 在终端 ⌘V 回车后输入 /hooks 按 t 信任")
    }

    func setAntigravityDesktopSyncEnabled(_ enabled: Bool) {
        settings.antigravityDesktopSyncEnabled = enabled
        if enabled {
            if !AntigravityDesktopObserver.isAccessibilityTrusted() {
                AntigravityDesktopObserver.requestAccessibilityPermission()
                showToast("请在系统设置中勾选 Brownie 的「辅助功能」权限")
            } else {
                showToast("已开启 Antigravity 桌面同步")
            }
            desktopObserver.start()
        } else {
            desktopObserver.stop()
            desktopSyncState = .disabled
            showToast("已暂停 Antigravity 桌面同步")
        }
        persistState()
    }

    func requestAccessibilityPermission() {
        AntigravityDesktopObserver.requestAccessibilityPermission()
        if settings.antigravityDesktopSyncEnabled {
            desktopObserver.pollNow()
        }
    }

    func copyAntigravityDiagnostic() {
        desktopObserver.captureDiagnosticReport { [weak self] report in
            guard let self else { return }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(report, forType: .string)
            self.audio.playSfx(.tack)
            self.showToast("已复制桌面同步诊断信息")
        }
    }

    func checkForUpdates(manual: Bool = true) {
        switch updateState {
        case .checking, .downloading, .installing:
            return
        default:
            break
        }

        if manual {
            updateState = .checking
            dismissedUpdateBuild = nil
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            let nextState = await self.updater.checkForUpdates(manual: manual)
            self.updateState = nextState

            guard manual else { return }
            switch nextState {
            case .available(let manifest):
                self.showToast("发现新版本 v\(manifest.version)")
            case .upToDate:
                self.showToast("当前已是最新版本")
            case .failed(let message):
                self.showToast(message)
            default:
                break
            }
        }
    }

    func installAvailableUpdate() {
        guard let manifest = availableUpdateManifest, !isUpdating else {
            return
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await self.updater.installUpdate(
                manifest,
                onStateChange: { [weak self] nextState in
                    self?.updateState = nextState
                },
                onBeforeTerminate: { [weak self] in
                    self?.persistStateSynchronously()
                }
            )
            if case .failed(let message) = result {
                self.updateState = result
                self.showToast(message)
            }
        }
    }

    func dismissAvailableUpdateBanner() {
        if let manifest = availableUpdateManifest {
            dismissedUpdateBuild = manifest.build
        }
    }

    func setRemoteBridgeEnabled(_ enabled: Bool) {
        settings.remoteBridgeEnabled = enabled
        if enabled {
            httpBridge.start()
            showToast("已开启云端桥接 · 127.0.0.1:\(httpBridge.config.port)")
        } else {
            httpBridge.stop()
            isRemoteBridgeListening = false
            isRemoteExtensionConnected = false
            showToast("已暂停云端桥接")
        }
        persistState()
    }

    func copyRemoteBridgeToken() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(httpBridge.config.token, forType: .string)
        audio.playSfx(.tack)
        showToast("已复制桥接 Token · 粘贴到浏览器插件即可同步云端对话")
    }

    func openChromeExtensionFolder() {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let resourceURL = Bundle.main.resourceURL {
            candidates.append(resourceURL.appendingPathComponent("ChromeExtension", isDirectory: true))
        }
        candidates.append(
            URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
                .appendingPathComponent("Extensions/brownie-antigravity-bridge", isDirectory: true)
        )
        candidates.append(
            fm.homeDirectoryForCurrentUser
                .appendingPathComponent("Projects/Brownie/Extensions/brownie-antigravity-bridge", isDirectory: true)
        )

        if let folderURL = candidates.first(where: {
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: $0.path, isDirectory: &isDir) && isDir.boolValue
        }) {
            NSWorkspace.shared.activateFileViewerSelecting([folderURL])
        } else {
            showToast("未找到浏览器扩展目录")
        }
    }

    func sendTestEvent() {
        testEventCounter &+= 1
        let demoId = "demo-brownie-test"
        let currentStatus = sessions.first(where: { $0.id == demoId && !$0.isArchived })?.status

        let event: HookEvent
        switch currentStatus {
        case .running:
            event = HookEvent(
                source: .antigravity,
                eventName: "PreToolUse",
                sessionId: demoId,
                cwd: FileManager.default.homeDirectoryForCurrentUser.path,
                pendingCommand: "demo: 要不要放行这条测试审批？",
                status: .waiting,
                timestamp: Date(),
                shouldUpdateTitle: false
            )
        case .waiting:
            event = HookEvent(
                source: .antigravity,
                eventName: "Stop",
                sessionId: demoId,
                cwd: FileManager.default.homeDirectoryForCurrentUser.path,
                summary: "测试事件已完成",
                status: .done,
                timestamp: Date(),
                shouldUpdateTitle: false
            )
        default:
            event = HookEvent(
                source: .antigravity,
                eventName: "PreInvocation",
                sessionId: demoId,
                cwd: FileManager.default.homeDirectoryForCurrentUser.path,
                promptText: "体验测试任务 #\(testEventCounter)",
                status: .running,
                timestamp: Date(),
                shouldUpdateTitle: true,
                conversationTitle: "体验测试任务 #\(testEventCounter)"
            )
        }

        if isStarted && settings.antigravityEnabled {
            let targetSocketPath = socketServer.socketPath
            Task { @MainActor [weak self] in
                let sent = await Task.detached(priority: .utility) {
                    SocketClient.send(event: event, socketPath: targetSocketPath, timeoutMs: 80)
                }.value
                if !sent {
                    self?.ingestEvent(event, ignoreEnabledToggle: true)
                }
            }
        } else {
            ingestEvent(event, ignoreEnabledToggle: true)
        }
        showToast("已发送本地模拟任务（仅 Brownie 内部演示）")
    }

    // MARK: - Formatting

    func elapsedText(for session: SessionRecord) -> String {
        let end = session.endedAt ?? now
        let totalSeconds = max(0, Int(end.timeIntervalSince(session.startedAt)))
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    // MARK: - Return Reminder & Timers

    private func triggerReturnReminderIfNeeded(leavingSessionId: String) {
        pruneReturnStack()
        guard let returnSession = topReturnSession,
              returnSession.id != leavingSessionId else {
            return
        }

        let current = Date()
        if let lastForSession = lastReturnReminderBySession[returnSession.id],
           current.timeIntervalSince(lastForSession) < 5.0 {
            return
        }

        lastReturnReminderBySession[returnSession.id] = current
        notifications.notifyReturnToPrevious(session: returnSession)
        showToast("🔖 回到刚才：\(returnSession.title)")
    }

    private func openReturnedSession(_ sessionId: String) {
        if let session = sessions.first(where: { $0.id == sessionId && !$0.isArchived && $0.status != .freeing }) {
            returnStack.remove(sessionId)
            activeFocusSessionId = session.id
            expandedId = session.id
            audio.playSfx(.poke)
            WindowFocuser.focus(targetApp: session.targetApp, source: session.source, cwd: session.cwd)
            persistState()
        } else {
            returnToPreviousSession()
        }
    }

    private func onTick() {
        now = Date()
        let active = httpBridge.isExtensionRecentlyActive()
        if active != isRemoteExtensionConnected {
            isRemoteExtensionConnected = active
        }
        if ensureTodayDayKey() {
            persistState()
        }
        titleRefreshTickCounter += 1
        if titleRefreshTickCounter % 4 == 0 {
            refreshActiveConversationTitles(force: false)
            refreshCodexLocalSessions()
            refreshAntigravityLocalSessions()
        }
    }

    private func refreshAntigravityLocalSessions() {
        guard settings.antigravityEnabled, !isAntigravitySyncInFlight else { return }
        let nowDate = Date()
        let trackedIds = Set(
            sessions
                .filter {
                    !$0.isArchived
                        && $0.source == .antigravity
                        && !$0.isRemote
                        && !$0.id.hasPrefix("demo-")
                }
                .map(\.id)
        )
        isAntigravitySyncInFlight = true
        let resolver = titleResolver
        Task { @MainActor [weak self] in
            let discovered = await resolver.discoverActiveAntigravityThreads(
                now: nowDate,
                trackedSessionIds: trackedIds
            )
            guard let self else { return }
            self.isAntigravitySyncInFlight = false
            self.applyDiscoveredAntigravityThreads(discovered, now: Date())
        }
    }

    private func applyDiscoveredAntigravityThreads(_ discovered: [DiscoveredAntigravityThread], now: Date) {
        guard settings.antigravityEnabled, !discovered.isEmpty else { return }

        var didChange = false
        var lullabyDirty = false
        var newlyWaitingSessions: [SessionRecord] = []
        var newlyCompletedSessions: [SessionRecord] = []

        for thread in discovered {
            if ignoredSessionIds.contains(thread.sessionId)
                || BrownieIgnoreTag.matches(thread.title?.title, stripBootstrap: false) {
                continue
            }
            let activityDate = thread.updatedAt
            let ageSinceActivity = (activityDate == .distantPast) ? .infinity : now.timeIntervalSince(activityDate)
            let existingIndex = sessions.firstIndex(where: { $0.id == thread.sessionId })

            switch thread.runtimeState {
            case .running, .waiting:
                antigravityIdleStreakBySessionId.removeValue(forKey: thread.sessionId)
                let targetStatus: AgentStatus = (thread.runtimeState == .waiting) ? .waiting : .running
                let waitingLabel = (targetStatus == .waiting) ? "等待确认 / 授权" : nil

                if let idx = existingIndex {
                    let existing = sessions[idx]
                    if !existing.isArchived && existing.status == .freeing {
                        continue
                    }

                    if existing.isArchived {
                        let archivedRef = existing.endedAt ?? existing.lastEventAt
                        guard ageSinceActivity <= 7200,
                              activityDate > archivedRef.addingTimeInterval(1.0) else {
                            continue
                        }
                        let event = HookEvent(
                            source: .antigravity,
                            eventName: "LocalSync",
                            sessionId: thread.sessionId,
                            cwd: thread.cwd ?? existing.cwd,
                            promptText: thread.title?.source == .prompt ? thread.title?.title : nil,
                            pendingCommand: waitingLabel,
                            summary: nil,
                            status: targetStatus,
                            timestamp: now,
                            shouldUpdateTitle: false,
                            clientApp: "Antigravity",
                            deepLinkURL: existing.deepLinkURL,
                            isRemote: false,
                            conversationTitle: thread.title?.source == .canonical ? thread.title?.title : nil
                        )
                        ingestEvent(event, ignoreEnabledToggle: false)
                        continue
                    }

                    if let cwd = thread.cwd, !cwd.isEmpty, sessions[idx].cwd != cwd {
                        sessions[idx].cwd = cwd
                        didChange = true
                    }
                    if !sessions[idx].isTitleCustom,
                       sessions[idx].titleSource != .custom,
                       let resolved = thread.title {
                        let shouldUpgradeCanonical = resolved.source == .canonical
                            && (sessions[idx].titleSource != .canonical || sessions[idx].title != resolved.title)
                        let shouldUpgradeFallback = resolved.source == .prompt
                            && sessions[idx].titleSource == .fallback
                            && sessions[idx].title != resolved.title
                        if shouldUpgradeCanonical || shouldUpgradeFallback {
                            sessions[idx].title = resolved.title
                            sessions[idx].titleSource = resolved.source
                            didChange = true
                        }
                    }

                    let ageSinceLastEvent = now.timeIntervalSince(sessions[idx].lastEventAt)
                    let currentStatus = sessions[idx].status
                    if currentStatus == .done || currentStatus == .error || currentStatus == .ended {
                        if ageSinceActivity < 1800
                            && ageSinceLastEvent >= 4.0
                            && activityDate > sessions[idx].lastEventAt.addingTimeInterval(1.0) {
                            sessions[idx].status = targetStatus
                            sessions[idx].endedAt = nil
                            sessions[idx].pendingCommand = (targetStatus == .waiting) ? (sessions[idx].pendingCommand ?? waitingLabel) : nil
                            sessions[idx].lastEventAt = now
                            didChange = true
                            lullabyDirty = true
                            if targetStatus == .waiting {
                                newlyWaitingSessions.append(sessions[idx])
                            }
                        }
                    } else if currentStatus == .running && targetStatus == .waiting && ageSinceLastEvent >= 2.0 {
                        sessions[idx].status = .waiting
                        sessions[idx].pendingCommand = sessions[idx].pendingCommand ?? waitingLabel
                        sessions[idx].lastEventAt = now
                        didChange = true
                        newlyWaitingSessions.append(sessions[idx])
                    } else if currentStatus == .waiting && targetStatus == .running && ageSinceLastEvent >= 4.0 {
                        sessions[idx].status = .running
                        sessions[idx].pendingCommand = nil
                        sessions[idx].lastEventAt = now
                        didChange = true
                    }
                } else {
                    guard ageSinceActivity <= 7200 else {
                        continue
                    }
                    let event = HookEvent(
                        source: .antigravity,
                        eventName: "LocalSync",
                        sessionId: thread.sessionId,
                        cwd: thread.cwd,
                        promptText: thread.title?.source == .prompt ? thread.title?.title : nil,
                        pendingCommand: waitingLabel,
                        summary: nil,
                        status: targetStatus,
                        timestamp: now,
                        shouldUpdateTitle: false,
                        clientApp: "Antigravity",
                        deepLinkURL: nil,
                        isRemote: false,
                        conversationTitle: thread.title?.source == .canonical ? thread.title?.title : nil
                    )
                    ingestEvent(event, ignoreEnabledToggle: false)
                }

            case .idle:
                guard let idx = existingIndex else {
                    continue
                }
                let existing = sessions[idx]
                guard !existing.isArchived && (existing.status == .running || existing.status == .waiting) else {
                    antigravityIdleStreakBySessionId.removeValue(forKey: thread.sessionId)
                    continue
                }
                guard now.timeIntervalSince(existing.lastEventAt) >= 4.0 else {
                    continue
                }
                let streak = antigravityIdleStreakBySessionId[thread.sessionId, default: 0] + 1
                if streak >= 2 {
                    antigravityIdleStreakBySessionId.removeValue(forKey: thread.sessionId)
                    sessions[idx].status = .done
                    sessions[idx].endedAt = now
                    sessions[idx].pendingCommand = nil
                    didChange = true
                    lullabyDirty = true
                    newlyCompletedSessions.append(sessions[idx])
                } else {
                    antigravityIdleStreakBySessionId[thread.sessionId] = streak
                }
            }
        }

        if didChange {
            persistState()
        }
        if lullabyDirty {
            audio.setLullabyMode(activeSessions.isEmpty)
        }
        for waiting in newlyWaitingSessions {
            handleStatusTransition(to: .waiting, record: waiting)
        }
        for completed in newlyCompletedSessions {
            handleStatusTransition(to: .done, record: completed)
        }
    }

    private func refreshCodexLocalSessions() {
        guard settings.codexEnabled, !isCodexSyncInFlight else { return }
        let nowDate = Date()
        let trackedIds = Set(
            sessions
                .filter {
                    !$0.isArchived
                        && $0.source == .codex
                        && !$0.isRemote
                        && !$0.id.hasPrefix("demo-")
                }
                .map(\.id)
        )
        isCodexSyncInFlight = true
        let resolver = titleResolver
        Task { @MainActor [weak self] in
            let discovered = await resolver.discoverActiveCodexThreads(
                now: nowDate,
                trackedSessionIds: trackedIds
            )
            guard let self else { return }
            self.isCodexSyncInFlight = false
            self.applyDiscoveredCodexThreads(discovered, now: Date())
        }
    }

    private func applyDiscoveredCodexThreads(_ discovered: [DiscoveredCodexThread], now: Date) {
        guard settings.codexEnabled, !discovered.isEmpty else { return }

        var didChange = false
        var lullabyDirty = false
        var newlyWaitingSessions: [SessionRecord] = []
        var newlyCompletedSessions: [SessionRecord] = []

        for thread in discovered where !thread.isSubagent {
            if ignoredSessionIds.contains(thread.sessionId)
                || BrownieIgnoreTag.matches(thread.title?.title, stripBootstrap: false) {
                continue
            }
            let activityDate = max(thread.updatedAt, thread.rolloutModificationDate ?? .distantPast)
            let ageSinceActivity = now.timeIntervalSince(activityDate)
            let existingIndex = sessions.firstIndex(where: { $0.id == thread.sessionId })

            switch thread.runtimeState {
            case .running, .waiting:
                codexIdleStreakBySessionId.removeValue(forKey: thread.sessionId)
                let targetStatus: AgentStatus = (thread.runtimeState == .waiting) ? .waiting : .running

                if let idx = existingIndex {
                    let existing = sessions[idx]
                    if !existing.isArchived && existing.status == .freeing {
                        continue
                    }

                    if existing.isArchived {
                        let archivedRef = existing.endedAt ?? existing.lastEventAt
                        guard ageSinceActivity <= 7200,
                              activityDate > archivedRef.addingTimeInterval(1.0) else {
                            continue
                        }
                        let event = HookEvent(
                            source: .codex,
                            eventName: "LocalSync",
                            sessionId: thread.sessionId,
                            cwd: thread.cwd ?? existing.cwd,
                            promptText: thread.title?.source == .prompt ? thread.title?.title : nil,
                            pendingCommand: targetStatus == .waiting ? thread.pendingCommand : nil,
                            summary: nil,
                            status: targetStatus,
                            timestamp: now,
                            shouldUpdateTitle: false,
                            clientApp: nil,
                            deepLinkURL: existing.deepLinkURL,
                            isRemote: false,
                            conversationTitle: thread.title?.source == .canonical ? thread.title?.title : nil,
                            transcriptPath: thread.rolloutPath ?? existing.transcriptPath
                        )
                        ingestEvent(event, ignoreEnabledToggle: false)
                        continue
                    }

                    if let cwd = thread.cwd, !cwd.isEmpty, sessions[idx].cwd != cwd {
                        sessions[idx].cwd = cwd
                        didChange = true
                    }
                    if let rolloutPath = thread.rolloutPath, !rolloutPath.isEmpty, sessions[idx].transcriptPath != rolloutPath {
                        sessions[idx].transcriptPath = rolloutPath
                        didChange = true
                    }
                    if !sessions[idx].isTitleCustom,
                       sessions[idx].titleSource != .custom,
                       let resolved = thread.title {
                        let shouldUpgradeCanonical = resolved.source == .canonical
                            && (sessions[idx].titleSource != .canonical || sessions[idx].title != resolved.title)
                        let shouldUpgradeFallback = resolved.source == .prompt
                            && sessions[idx].titleSource == .fallback
                            && sessions[idx].title != resolved.title
                        if shouldUpgradeCanonical || shouldUpgradeFallback {
                            sessions[idx].title = resolved.title
                            sessions[idx].titleSource = resolved.source
                            didChange = true
                        }
                    }

                    let ageSinceLastEvent = now.timeIntervalSince(sessions[idx].lastEventAt)
                    let currentStatus = sessions[idx].status
                    if currentStatus == .done || currentStatus == .error || currentStatus == .ended {
                        if ageSinceActivity < 1800
                            && ageSinceLastEvent >= 4.0
                            && activityDate > sessions[idx].lastEventAt.addingTimeInterval(1.0) {
                            sessions[idx].status = targetStatus
                            sessions[idx].endedAt = nil
                            sessions[idx].pendingCommand = (targetStatus == .waiting) ? thread.pendingCommand : nil
                            sessions[idx].lastEventAt = now
                            didChange = true
                            lullabyDirty = true
                            if targetStatus == .waiting {
                                newlyWaitingSessions.append(sessions[idx])
                            }
                        }
                    } else if currentStatus == .running && targetStatus == .waiting && ageSinceLastEvent >= 2.0 {
                        sessions[idx].status = .waiting
                        sessions[idx].pendingCommand = thread.pendingCommand
                        sessions[idx].lastEventAt = now
                        didChange = true
                        newlyWaitingSessions.append(sessions[idx])
                    } else if currentStatus == .waiting && targetStatus == .running && ageSinceLastEvent >= 4.0 {
                        sessions[idx].status = .running
                        sessions[idx].pendingCommand = nil
                        sessions[idx].lastEventAt = now
                        didChange = true
                    }
                } else {
                    guard ageSinceActivity <= 7200 else {
                        continue
                    }
                    let event = HookEvent(
                        source: .codex,
                        eventName: "LocalSync",
                        sessionId: thread.sessionId,
                        cwd: thread.cwd,
                        promptText: thread.title?.source == .prompt ? thread.title?.title : nil,
                        pendingCommand: targetStatus == .waiting ? thread.pendingCommand : nil,
                        summary: nil,
                        status: targetStatus,
                        timestamp: now,
                        shouldUpdateTitle: false,
                        clientApp: nil,
                        deepLinkURL: nil,
                        isRemote: false,
                        conversationTitle: thread.title?.source == .canonical ? thread.title?.title : nil,
                        transcriptPath: thread.rolloutPath
                    )
                    ingestEvent(event, ignoreEnabledToggle: false)
                }

            case .idle:
                guard let idx = existingIndex else {
                    continue
                }
                let existing = sessions[idx]
                guard !existing.isArchived && (existing.status == .running || existing.status == .waiting) else {
                    codexIdleStreakBySessionId.removeValue(forKey: thread.sessionId)
                    continue
                }
                guard now.timeIntervalSince(existing.lastEventAt) >= 4.0 else {
                    continue
                }
                let streak = codexIdleStreakBySessionId[thread.sessionId, default: 0] + 1
                if streak >= 2 {
                    codexIdleStreakBySessionId.removeValue(forKey: thread.sessionId)
                    sessions[idx].status = .done
                    sessions[idx].endedAt = now
                    sessions[idx].pendingCommand = nil
                    didChange = true
                    lullabyDirty = true
                    newlyCompletedSessions.append(sessions[idx])
                } else {
                    codexIdleStreakBySessionId[thread.sessionId] = streak
                }
            }
        }

        if didChange {
            persistState()
        }
        if lullabyDirty {
            audio.setLullabyMode(activeSessions.isEmpty)
        }
        for waiting in newlyWaitingSessions {
            handleStatusTransition(to: .waiting, record: waiting)
        }
        for completed in newlyCompletedSessions {
            handleStatusTransition(to: .done, record: completed)
        }
    }

    private func scheduleTitleResolution(for record: SessionRecord, force: Bool) {
        let nowDate = Date()
        if !force,
           let last = lastTitleLookupAtBySession[record.id],
           nowDate.timeIntervalSince(last) < 2.0 {
            return
        }
        lastTitleLookupAtBySession[record.id] = nowDate
        let request = TitleLookupRequest(
            sessionId: record.id,
            source: record.source,
            transcriptPath: record.transcriptPath
        )
        let resolver = titleResolver
        Task { @MainActor [weak self] in
            guard let resolved = await resolver.resolve(request) else { return }
            self?.applyResolvedTitles([request.sessionId: resolved])
        }
    }

    private func refreshActiveConversationTitles(force: Bool) {
        guard !isTitleRefreshInFlight else { return }
        let nowDate = Date()
        var requests: [TitleLookupRequest] = []

        for record in sessions {
            guard !record.isArchived,
                  record.status != .freeing,
                  !record.isRemote,
                  !record.id.hasPrefix("demo-") else {
                continue
            }
            let needsTitle = !record.isTitleCustom && record.titleSource != .custom
            let needsRuntimeCheck = record.source == .antigravity
                && (record.status == .running || record.status == .waiting || record.status == .done)
            guard needsTitle || needsRuntimeCheck else {
                continue
            }
            if !force,
               let last = lastTitleLookupAtBySession[record.id],
               nowDate.timeIntervalSince(last) < 2.0 {
                continue
            }
            lastTitleLookupAtBySession[record.id] = nowDate
            requests.append(
                TitleLookupRequest(
                    sessionId: record.id,
                    source: record.source,
                    transcriptPath: record.transcriptPath
                )
            )
        }

        guard !requests.isEmpty else { return }
        isTitleRefreshInFlight = true
        let resolver = titleResolver
        Task { @MainActor [weak self] in
            let metadataMap = await resolver.resolveMetadataBatch(requests)
            guard let self else { return }
            self.isTitleRefreshInFlight = false
            self.applyResolvedMetadata(metadataMap)
        }
    }

    private func applyResolvedMetadata(_ metadataMap: [String: ResolvedConversationMetadata]) {
        guard !metadataMap.isEmpty else { return }
        let nowDate = Date()
        var didChange = false
        var lullabyDirty = false
        var newlyWaitingSessions: [SessionRecord] = []
        var newlyCompletedSessions: [SessionRecord] = []
        var sessionIdsToRemove = Set<String>()
        var ignoredIdsFound = Set<String>()

        for index in sessions.indices {
            let record = sessions[index]
            guard let meta = metadataMap[record.id] else {
                continue
            }

            if meta.isIgnored || BrownieIgnoreTag.matches(meta.title?.title, stripBootstrap: false) {
                ignoredIdsFound.insert(record.id)
                sessionIdsToRemove.insert(record.id)
                continue
            }

            if record.source == .codex
                && (ConversationTitleResolver.isCodexInternalMemoryCwd(record.cwd)
                    || (!record.isTitleCustom
                        && record.titleSource != .custom
                        && ConversationTitleResolver.isCodexInternalPrompt(meta.title?.title))) {
                ignoredIdsFound.insert(record.id)
                sessionIdsToRemove.insert(record.id)
                continue
            }

            if !record.isTitleCustom,
               record.titleSource != .custom,
               let resolved = meta.title {
                let shouldUpgradeCanonical = resolved.source == .canonical
                    && (record.titleSource != .canonical || record.title != resolved.title)
                let shouldUpgradeFallback = resolved.source == .prompt
                    && record.titleSource == .fallback
                    && record.title != resolved.title
                if shouldUpgradeCanonical || shouldUpgradeFallback {
                    sessions[index].title = resolved.title
                    sessions[index].titleSource = resolved.source
                    didChange = true
                }
            }

            if record.source == .antigravity,
               !record.isRemote,
               !record.isArchived,
               record.status != .freeing,
               let runtimeState = meta.antigravityRuntimeState {
                let ageSinceLastEvent = nowDate.timeIntervalSince(record.lastEventAt)
                guard ageSinceLastEvent >= 4.0 else {
                    continue
                }

                switch runtimeState {
                case .waiting:
                    antigravityIdleStreakBySessionId.removeValue(forKey: record.id)
                    if record.status != .waiting {
                        if record.status == .done && ageSinceLastEvent >= 1800 {
                            continue
                        }
                        sessions[index].status = .waiting
                        sessions[index].endedAt = nil
                        sessions[index].pendingCommand = sessions[index].pendingCommand ?? "等待确认 / 授权"
                        sessions[index].lastEventAt = nowDate
                        didChange = true
                        lullabyDirty = true
                        newlyWaitingSessions.append(sessions[index])
                    }

                case .running:
                    antigravityIdleStreakBySessionId.removeValue(forKey: record.id)
                    if (record.status == .done && ageSinceLastEvent < 1800) || record.status == .waiting {
                        sessions[index].status = .running
                        sessions[index].endedAt = nil
                        sessions[index].pendingCommand = nil
                        sessions[index].lastEventAt = nowDate
                        didChange = true
                        lullabyDirty = true
                    }

                case .idle:
                    if record.status == .running || record.status == .waiting {
                        let streak = antigravityIdleStreakBySessionId[record.id, default: 0] + 1
                        if streak >= 2 {
                            antigravityIdleStreakBySessionId.removeValue(forKey: record.id)
                            sessions[index].status = .done
                            sessions[index].endedAt = nowDate
                            sessions[index].pendingCommand = nil
                            didChange = true
                            lullabyDirty = true
                            newlyCompletedSessions.append(sessions[index])
                        } else {
                            antigravityIdleStreakBySessionId[record.id] = streak
                        }
                    } else {
                        antigravityIdleStreakBySessionId.removeValue(forKey: record.id)
                    }
                }
            }
        }

        if !ignoredIdsFound.isEmpty {
            ignoredSessionIds.formUnion(ignoredIdsFound)
        }
        if !sessionIdsToRemove.isEmpty {
            if removeSessionsAndCleanup(sessionIdsToRemove) {
                didChange = true
                lullabyDirty = true
            }
        }

        if didChange {
            persistState()
        }
        if lullabyDirty {
            audio.setLullabyMode(activeSessions.isEmpty)
        }
        for waiting in newlyWaitingSessions {
            handleStatusTransition(to: .waiting, record: waiting)
        }
        for completed in newlyCompletedSessions {
            handleStatusTransition(to: .done, record: completed)
        }
    }

    private func applyResolvedTitles(_ resolvedMap: [String: ResolvedConversationTitle]) {
        guard !resolvedMap.isEmpty else { return }
        var didChange = false
        for index in sessions.indices {
            let record = sessions[index]
            guard !record.isTitleCustom,
                  record.titleSource != .custom,
                  let resolved = resolvedMap[record.id] else {
                continue
            }
            let shouldUpgradeCanonical = resolved.source == .canonical
                && (record.titleSource != .canonical || record.title != resolved.title)
            let shouldUpgradeFallback = resolved.source == .prompt
                && record.titleSource == .fallback
                && record.title != resolved.title
            if shouldUpgradeCanonical || shouldUpgradeFallback {
                sessions[index].title = resolved.title
                sessions[index].titleSource = resolved.source
                didChange = true
            }
        }
        if didChange {
            persistState()
        }
    }

    @discardableResult
    private func ensureTodayDayKey() -> Bool {
        let today = Self.currentDayKey()
        guard freedCountDayKey != today else { return false }
        freedCountDayKey = today
        freedTodayCount = 0
        return true
    }

    private func purgeIgnoredSessions(_ ids: Set<String>, forcePersist: Bool = false) {
        guard !ids.isEmpty else {
            if forcePersist {
                persistState()
            }
            return
        }
        ignoredSessionIds.formUnion(ids)
        let didRemove = removeSessionsAndCleanup(ids)
        if didRemove {
            audio.setLullabyMode(activeSessions.isEmpty)
        }
        if didRemove || forcePersist {
            persistState()
        }
    }

    @discardableResult
    private func removeSessionsAndCleanup(_ ids: Set<String>) -> Bool {
        guard !ids.isEmpty else { return false }
        let beforeCount = sessions.count
        sessions.removeAll { ids.contains($0.id) }
        var didChange = (sessions.count != beforeCount)

        for id in ids {
            if trackedDesktopSessionIds.remove(id) != nil { didChange = true }
            if desktopIdleStreakBySessionId.removeValue(forKey: id) != nil { didChange = true }
            if desktopCanonicalTitles.removeValue(forKey: id) != nil { didChange = true }
            if codexIdleStreakBySessionId.removeValue(forKey: id) != nil { didChange = true }
            if antigravityIdleStreakBySessionId.removeValue(forKey: id) != nil { didChange = true }
            if pokeBubbles.removeValue(forKey: id) != nil { didChange = true }
            if squishedIds.remove(id) != nil { didChange = true }
            if freeingStartedAt.removeValue(forKey: id) != nil { didChange = true }
            if lastTitleLookupAtBySession.removeValue(forKey: id) != nil { didChange = true }
            if freeingTokens.removeValue(forKey: id) != nil { didChange = true }
        }

        if let activeId = activeFocusSessionId, ids.contains(activeId) {
            activeFocusSessionId = nil
            didChange = true
        }
        if let currentExpanded = expandedId, ids.contains(currentExpanded) {
            expandedId = nil
            didChange = true
        }
        if let editingId = editingTitleSessionId, ids.contains(editingId) {
            editingTitleSessionId = nil
            draftTitle = ""
            didChange = true
        }

        let validIds = activeSelectableSessionIds()
        let beforeStack = returnStack.items
        returnStack.prune(keeping: validIds)
        if returnStack.items != beforeStack {
            didChange = true
        }
        return didChange
    }

    private func pruneReturnStack() {
        returnStack.prune(keeping: activeSelectableSessionIds())
    }

    private func activeSelectableSessionIds() -> Set<String> {
        Set(
            sessions
                .filter { !$0.isArchived && $0.status != .freeing }
                .map(\.id)
        )
    }

    private func showToast(_ message: String) {
        statusMessage = message
        toastToken &+= 1
        let expected = toastToken
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard let self, self.toastToken == expected else { return }
            self.statusMessage = nil
        }
    }

    private func nextToken(_ storage: inout [String: UInt64], for key: String) -> UInt64 {
        let next = storage[key, default: 0] &+ 1
        storage[key] = next
        return next
    }

    // MARK: - Persistence

    private func snapshot() -> PersistedState {
        PersistedState(
            sessions: sessions,
            notes: notes,
            freedTodayCount: freedTodayCount,
            freedCountDayKey: freedCountDayKey,
            settings: settings,
            activeFocusSessionId: activeFocusSessionId,
            returnStack: returnStack
        )
    }

    private static func readState(from url: URL) -> PersistedState? {
        guard let data = try? Data(contentsOf: url) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(PersistedState.self, from: data)
    }

    private func applyLoadedState(_ loaded: PersistedState?) {
        guard let loaded else { return }

        sessions = loaded.sessions
        notes = loaded.notes
        settings = loaded.settings
        freedTodayCount = loaded.freedTodayCount
        freedCountDayKey = loaded.freedCountDayKey
        activeFocusSessionId = loaded.activeFocusSessionId
        returnStack = loaded.returnStack

        // Archive and finalize any sessions persisted with .freeing status (including legacy archived entries).
        for index in sessions.indices where sessions[index].status == .freeing {
            sessions[index].isArchived = true
            sessions[index].status = .ended
            sessions[index].endedAt = sessions[index].endedAt ?? Date()
        }

        // Remove previously persisted Codex app-generated / memory consolidation background tasks.
        var persistedIgnoredIds = Set<String>()
        sessions.removeAll { record in
            let isInternalCodex = record.source == .codex
                && (ConversationTitleResolver.isCodexInternalMemoryCwd(record.cwd)
                    || (!record.isTitleCustom
                        && record.titleSource != .custom
                        && ConversationTitleResolver.isCodexInternalPrompt(record.title)))
            if isInternalCodex || BrownieIgnoreTag.matches(record.title, stripBootstrap: false) {
                persistedIgnoredIds.insert(record.id)
                return true
            }
            return false
        }
        ignoredSessionIds.formUnion(persistedIgnoredIds)

        let validIds = activeSelectableSessionIds()
        returnStack.prune(keeping: validIds)
        if let activeId = activeFocusSessionId, !validIds.contains(activeId) {
            activeFocusSessionId = nil
        }

        ensureTodayDayKey()
        audio.isSfxEnabled = settings.sfxEnabled
    }

    private func persistState() {
        let state = snapshot()
        let url = stateFileURL
        persistenceQueue.async {
            Self.writeStateAtomically(state, to: url)
        }
    }

    private func persistStateSynchronously() {
        let state = snapshot()
        let url = stateFileURL
        persistenceQueue.sync {
            Self.writeStateAtomically(state, to: url)
        }
    }

    nonisolated private static func writeStateAtomically(_ state: PersistedState, to url: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(state) else { return }

        let parent = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            // Silently ignore transient write errors to keep menu bar companion responsive.
        }
    }

    private static func defaultStateFileURL() -> URL {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("Brownie", isDirectory: true)
            .appendingPathComponent("state.json")
    }

    private static func currentDayKey() -> String {
        dayFormatter.string(from: Date())
    }

    private static func displaySortRank(for status: AgentStatus) -> Int {
        switch status {
        case .freeing: return 0
        case .waiting: return 1
        case .running: return 2
        case .error: return 3
        case .done: return 4
        case .ended: return 5
        }
    }
}
