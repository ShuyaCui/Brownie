import Foundation

public struct AXRect: Codable, Sendable, Equatable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public var minX: Double { x }
    public var maxX: Double { x + width }
    public var minY: Double { y }
    public var maxY: Double { y + height }

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct AXNodeSnapshot: Codable, Sendable, Equatable {
    public let index: Int
    public let parentIndex: Int?
    public let depth: Int
    public let role: String
    public let subrole: String
    public let title: String
    public let description: String
    public let value: String
    public let help: String
    public let url: String
    public let domClassList: String
    public let domIdentifier: String
    public let frame: AXRect?
    public let isSelected: Bool
    public let isBusy: Bool
    public let isPressActionable: Bool

    public init(
        index: Int,
        parentIndex: Int? = nil,
        depth: Int = 0,
        role: String,
        subrole: String = "",
        title: String = "",
        description: String = "",
        value: String = "",
        help: String = "",
        url: String = "",
        domClassList: String = "",
        domIdentifier: String = "",
        frame: AXRect? = nil,
        isSelected: Bool = false,
        isBusy: Bool = false,
        isPressActionable: Bool = false
    ) {
        self.index = index
        self.parentIndex = parentIndex
        self.depth = depth
        self.role = role
        self.subrole = subrole
        self.title = title
        self.description = description
        self.value = value
        self.help = help
        self.url = url
        self.domClassList = domClassList
        self.domIdentifier = domIdentifier
        self.frame = frame
        self.isSelected = isSelected
        self.isBusy = isBusy
        self.isPressActionable = isPressActionable
    }
}

public struct DesktopConversationSnapshot: Sendable, Equatable {
    public let sessionId: String
    public let title: String
    public let status: AgentStatus
    public let isUnread: Bool
    public let isSelected: Bool
    public let isRemote: Bool
    public let pendingCommand: String?
    public let deepLinkURL: String?
    public let nodeIndex: Int

    public var shouldSurface: Bool {
        status == .waiting || status == .running || status == .error || isUnread
    }

    public init(
        sessionId: String,
        title: String,
        status: AgentStatus,
        isUnread: Bool = false,
        isSelected: Bool = false,
        isRemote: Bool = true,
        pendingCommand: String? = nil,
        deepLinkURL: String? = nil,
        nodeIndex: Int
    ) {
        self.sessionId = sessionId
        self.title = title
        self.status = status
        self.isUnread = isUnread
        self.isSelected = isSelected
        self.isRemote = isRemote
        self.pendingCommand = pendingCommand
        self.deepLinkURL = deepLinkURL
        self.nodeIndex = nodeIndex
    }
}

public struct DesktopParseResult: Sendable, Equatable {
    public let conversations: [DesktopConversationSnapshot]
    public let sidebarNodeCount: Int
    public let activePaneStatus: AgentStatus?
    public let activePanePendingCommand: String?

    public init(
        conversations: [DesktopConversationSnapshot],
        sidebarNodeCount: Int,
        activePaneStatus: AgentStatus?,
        activePanePendingCommand: String?
    ) {
        self.conversations = conversations
        self.sidebarNodeCount = sidebarNodeCount
        self.activePaneStatus = activePaneStatus
        self.activePanePendingCommand = activePanePendingCommand
    }
}

public enum DesktopSidebarParser {
    private enum SectionKind: Equatable {
        case waiting
        case running
        case unread
        case idle
    }

    private struct SectionHeader {
        let minY: Double
        let kind: SectionKind
        let nodeIndex: Int
    }

    private static let waitingHeaders: Set<String> = [
        "needs you", "needs review", "needs approval", "waiting", "action required",
        "review required", "permission required", "approval needed",
        "需要你", "等待审批", "等待确认", "待审批", "待确认", "待处理",
        "待审核", "等待审核", "需要审核", "待授权", "等待授权", "需要授权", "需要审批"
    ]

    private static let runningHeaders: Set<String> = [
        "working", "running", "in progress", "active",
        "运行中", "进行中", "干活中"
    ]

    private static let unreadHeaders: Set<String> = [
        "unread", "未读"
    ]

    private static let idleHeaders: Set<String> = [
        "recent", "older", "today", "yesterday", "previous 7 days", "previous 30 days",
        "completed", "done", "finished", "pinned", "all", "conversations", "chats", "history",
        "最近", "更早", "今天", "昨天", "已完成", "置顶", "历史", "对话"
    ]

    private static let staticChromeLabels: Set<String> = [
        "new conversation", "new chat", "new project", "search", "projects",
        "scheduled tasks", "automations", "plugins", "customizations", "marketplace",
        "installed", "skills", "skills & rules", "rules", "custom agents", "mcp",
        "mcp servers", "settings", "preferences", "inbox", "home", "archived",
        "archive", "archived only", "show more", "show less", "expand", "collapse",
        "add resource", "remote", "this computer", "local", "account", "sign in",
        "sign out", "upgrade", "feedback", "help", "close", "minimize", "zoom",
        "antigravity", "google antigravity",
        "新对话", "新建对话", "新建项目", "搜索", "项目", "定时任务", "自动化",
        "插件", "扩展", "设置", "偏好设置", "收件箱", "首页", "已归档", "归档",
        "显示更多", "收起", "展开", "本地", "本机", "云端", "远程", "账号",
        "登录", "退出", "帮助", "反馈"
    ]

    private static let reservedURLIds: Set<String> = [
        "new", "settings", "setting", "home", "index", "login", "signin", "signup",
        "auth", "help", "docs", "all", "archived", "archive", "billing", "profile",
        "account", "projects", "plugins"
    ]

    private static let waitingBadgePatterns = [
        "needs you", "needs review", "needs approval", "waiting", "approval required",
        "action required", "review required", "permission required", "approval needed",
        "需要你", "等待审批", "等待确认", "待审批", "待确认", "待处理",
        "待审核", "等待审核", "需要审核", "待授权", "等待授权", "需要授权", "需要审批"
    ]

    private static let runningBadgePatterns = [
        "working", "running", "thinking", "in progress", "generating",
        "运行中", "进行中", "干活中", "思考中", "生成中"
    ]

    private static let unreadBadgePatterns = [
        "unread", "未读"
    ]

    private static let errorBadgePatterns = [
        "error", "failed", "出错", "失败", "报错"
    ]

    private static let strongApprovalButtonPatterns = [
        "approve", "allow", "allow once", "allow always", "proceed", "confirm",
        "allow command", "approve & run", "run command",
        "允许", "批准", "放行", "同意", "授权", "批准执行", "确认执行", "同意并运行"
    ]

    private static let denyButtonPatterns = [
        "deny", "reject", "拒绝"
    ]

    private static let stopButtonPatterns = [
        "stop", "stop generating", "cancel generation", "停止", "停止生成", "终止"
    ]

    private static let waitingClassHints = ["wait", "needs", "approval", "pending", "attention"]
    private static let runningClassHints = ["animate-spin", "spin", "pulse", "running", "working", "loading"]
    private static let unreadClassHints = ["unread"]
    private static let errorClassHints = ["error", "failed"]
    private static let selectedClassHints = ["selected", "active", "current"]

    private static let relativeTimeRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"^(?:now|just now|\d+\s*(?:s|sec|secs|m|min|mins|h|hr|hrs|d|w|mo|y)(?:\s*ago)?|刚刚|\d+\s*(?:秒|分钟|小时|天|周|个月|年)前?)$"#,
        options: [.caseInsensitive]
    )

    private static let trailingCountRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?:\s*\(\d+\)|\s+\d+)$"#,
        options: []
    )

    private static let uuidRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"\b([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\b"#,
        options: [.caseInsensitive]
    )

    private static let urlConvIdRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?:conversation://|/(?:c|conversations)/)([a-zA-Z0-9][a-zA-Z0-9._-]{2,127})(?:[/?#]|$)"#,
        options: [.caseInsensitive]
    )

    private static let titleSuffixRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"\s*(?:[-|—–]\s*(?:Google\s+)?Antigravity)\s*$"#,
        options: [.caseInsensitive]
    )

    // MARK: - Public API

    public static func normalizeTitleForMatching(_ raw: String) -> String {
        var text = cleanSingleLine(raw)
        text = stripAppTitleSuffix(text)
        while text.hasSuffix("…") {
            text.removeLast()
        }
        while text.hasSuffix("...") {
            text = String(text.dropLast(3))
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func stableSessionId(url: String?, title: String) -> String {
        if let rawURL = url?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawURL.isEmpty,
           let extracted = extractConversationId(from: rawURL) {
            return extracted
        }
        let normalized = normalizeTitleForMatching(title)
        let seed = normalized.isEmpty ? cleanSingleLine(title).lowercased() : normalized
        return "ag-desk-\(fnv1a64Hex(seed))"
    }

    public static func parse(
        windowFrame: AXRect,
        windowTitle: String,
        nodes: [AXNodeSnapshot]
    ) -> DesktopParseResult {
        let sidebarMaxX = windowFrame.width > 0
            ? min(max(windowFrame.width * 0.34, 240.0), 420.0)
            : 380.0

        var nodeByIndex: [Int: AXNodeSnapshot] = [:]
        nodeByIndex.reserveCapacity(nodes.count)
        var childrenByParent: [Int: [Int]] = [:]

        for node in nodes {
            nodeByIndex[node.index] = node
            if let parentIndex = node.parentIndex {
                childrenByParent[parentIndex, default: []].append(node.index)
            }
        }

        let sidebarNodeCount = nodes.reduce(0) { count, node in
            if let frame = node.frame {
                return count + ((frame.x - windowFrame.x < sidebarMaxX) ? 1 : 0)
            }
            return count + 1
        }

        let sectionHeaders = detectSectionHeaders(
            nodes: nodes,
            windowFrame: windowFrame,
            sidebarMaxX: sidebarMaxX
        )

        var acceptedRowIndices = Set<Int>()
        var rawConversations: [DesktopConversationSnapshot] = []

        let orderedSidebarNodes = nodes
            .filter { node in
                guard let frame = node.frame else { return false }
                return (frame.x - windowFrame.x) < sidebarMaxX
            }
            .sorted { lhs, rhs in
                let ly = lhs.frame?.minY ?? 0
                let ry = rhs.frame?.minY ?? 0
                if ly != ry { return ly < ry }
                if lhs.depth != rhs.depth { return lhs.depth < rhs.depth }
                return lhs.index < rhs.index
            }

        for node in orderedSidebarNodes {
            guard isEligibleRow(node) else { continue }
            guard let frame = node.frame,
                  frame.height >= 16,
                  frame.height <= 96,
                  frame.width >= 50 else {
                continue
            }
            guard !hasAcceptedAncestor(node, nodeByIndex: nodeByIndex, accepted: acceptedRowIndices) else {
                continue
            }

            let subtree = collectSubtree(rootIndex: node.index, childrenByParent: childrenByParent, nodeByIndex: nodeByIndex)
            guard let title = extractRowTitle(from: node, subtree: subtree) else {
                continue
            }
            guard !isRejectedRowTitle(title) else {
                continue
            }

            acceptedRowIndices.insert(node.index)

            let sectionKind = activeSectionKind(atY: frame.minY, headers: sectionHeaders)
            let inference = inferRowStatus(
                row: node,
                subtree: subtree,
                extractedTitle: title,
                sectionKind: sectionKind
            )
            let isSelected = subtree.contains { item in
                item.isSelected || containsAnyHint(item.domClassList.lowercased(), hints: selectedClassHints)
            }
            let deepLinkURL = extractDeepLinkURL(from: subtree)
            let sessionId = stableSessionId(url: deepLinkURL, title: title)

            rawConversations.append(
                DesktopConversationSnapshot(
                    sessionId: sessionId,
                    title: title,
                    status: inference.status,
                    isUnread: inference.isUnread,
                    isSelected: isSelected,
                    isRemote: true,
                    pendingCommand: inference.pendingCommand,
                    deepLinkURL: deepLinkURL,
                    nodeIndex: node.index
                )
            )
        }

        let mainPaneNodes = nodes.filter { node in
            guard let frame = node.frame else { return false }
            return (frame.x - windowFrame.x) >= sidebarMaxX
        }
        let mainPaneInfo = inspectMainPane(mainPaneNodes, nodeByIndex: nodeByIndex, childrenByParent: childrenByParent)

        var conversations = deduplicate(rawConversations)

        if let paneStatus = mainPaneInfo.status, paneStatus == .waiting || paneStatus == .running {
            let mainHeading = extractMainPaneHeading(from: mainPaneNodes)
            let cleanedWindowTitle = cleanDisplayTitle(windowTitle)
            let matchedIndex = findBestMatchingConversation(
                in: conversations,
                windowTitle: cleanedWindowTitle,
                mainHeading: mainHeading
            )

            if let idx = matchedIndex {
                let existing = conversations[idx]
                let mergedStatus = maxPriorityStatus(existing.status, paneStatus)
                let mergedPending: String?
                if mergedStatus == .waiting {
                    mergedPending = mainPaneInfo.pendingCommand ?? existing.pendingCommand
                } else {
                    mergedPending = existing.pendingCommand
                }
                conversations[idx] = DesktopConversationSnapshot(
                    sessionId: existing.sessionId,
                    title: existing.title,
                    status: mergedStatus,
                    isUnread: existing.isUnread,
                    isSelected: true,
                    isRemote: existing.isRemote,
                    pendingCommand: mergedPending,
                    deepLinkURL: existing.deepLinkURL,
                    nodeIndex: existing.nodeIndex
                )
            } else {
                let fallbackTitle = pickNonEmptyTitle(mainHeading, cleanedWindowTitle) ?? "Antigravity 桌面任务"
                let syntheticId = stableSessionId(url: nil, title: fallbackTitle)
                conversations.append(
                    DesktopConversationSnapshot(
                        sessionId: syntheticId,
                        title: fallbackTitle,
                        status: paneStatus,
                        isUnread: false,
                        isSelected: true,
                        isRemote: true,
                        pendingCommand: paneStatus == .waiting ? mainPaneInfo.pendingCommand : nil,
                        deepLinkURL: nil,
                        nodeIndex: -1
                    )
                )
                conversations = deduplicate(conversations)
            }
        }

        return DesktopParseResult(
            conversations: conversations,
            sidebarNodeCount: sidebarNodeCount,
            activePaneStatus: mainPaneInfo.status,
            activePanePendingCommand: mainPaneInfo.pendingCommand
        )
    }

    // MARK: - Section Detection

    private static func detectSectionHeaders(
        nodes: [AXNodeSnapshot],
        windowFrame: AXRect,
        sidebarMaxX: Double
    ) -> [SectionHeader] {
        var headers: [SectionHeader] = []
        for node in nodes {
            guard let frame = node.frame, (frame.x - windowFrame.x) < sidebarMaxX else { continue }
            guard node.role == "AXHeading" || node.role == "AXStaticText" || node.role == "AXButton" || node.role == "AXGroup" else {
                continue
            }
            let candidates = [node.title, node.value, node.description]
            for raw in candidates {
                let cleaned = cleanSingleLine(raw)
                guard !cleaned.isEmpty, cleaned.count <= 32 else { continue }
                if let kind = matchSectionKind(cleaned) {
                    headers.append(SectionHeader(minY: frame.minY, kind: kind, nodeIndex: node.index))
                    break
                }
            }
        }
        headers.sort { lhs, rhs in
            if lhs.minY != rhs.minY { return lhs.minY < rhs.minY }
            return lhs.nodeIndex < rhs.nodeIndex
        }
        return headers
    }

    private static func matchSectionKind(_ raw: String) -> SectionKind? {
        let stripped = stripTrailingCount(raw).lowercased()
        guard !stripped.isEmpty else { return nil }
        if waitingHeaders.contains(stripped) { return .waiting }
        if runningHeaders.contains(stripped) { return .running }
        if unreadHeaders.contains(stripped) { return .unread }
        if idleHeaders.contains(stripped) { return .idle }
        return nil
    }

    private static func activeSectionKind(atY y: Double, headers: [SectionHeader]) -> SectionKind? {
        var current: SectionKind?
        for header in headers where header.minY <= y + 2.0 {
            current = header.kind
        }
        return current
    }

    // MARK: - Row Extraction & Filtering

    private static func isEligibleRow(_ node: AXNodeSnapshot) -> Bool {
        switch node.role {
        case "AXLink", "AXButton", "AXRow", "AXCell":
            return true
        case "AXGroup":
            return node.isPressActionable || !node.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        default:
            return false
        }
    }

    private static func hasAcceptedAncestor(
        _ node: AXNodeSnapshot,
        nodeByIndex: [Int: AXNodeSnapshot],
        accepted: Set<Int>
    ) -> Bool {
        var cursor = node.parentIndex
        var guardCount = 0
        while let parentIdx = cursor, guardCount < 64 {
            if accepted.contains(parentIdx) {
                return true
            }
            cursor = nodeByIndex[parentIdx]?.parentIndex
            guardCount += 1
        }
        return false
    }

    private static func collectSubtree(
        rootIndex: Int,
        childrenByParent: [Int: [Int]],
        nodeByIndex: [Int: AXNodeSnapshot]
    ) -> [AXNodeSnapshot] {
        var result: [AXNodeSnapshot] = []
        var stack: [Int] = [rootIndex]
        var visited = Set<Int>()
        while let current = stack.popLast() {
            guard visited.insert(current).inserted, let node = nodeByIndex[current] else { continue }
            result.append(node)
            if let children = childrenByParent[current] {
                for child in children.reversed() {
                    stack.append(child)
                }
            }
        }
        return result
    }

    private static func extractRowTitle(from row: AXNodeSnapshot, subtree: [AXNodeSnapshot]) -> String? {
        let directCandidates = [row.title, row.value, row.description]
        for raw in directCandidates {
            if let valid = sanitizeRowCandidateTitle(raw) {
                return valid
            }
        }

        for node in subtree where node.role == "AXStaticText" || node.role == "AXHeading" {
            for raw in [node.value, node.title, node.description] {
                if let valid = sanitizeRowCandidateTitle(raw) {
                    return valid
                }
            }
        }

        return nil
    }

    private static func sanitizeRowCandidateTitle(_ raw: String) -> String? {
        let cleaned = cleanDisplayTitle(raw)
        guard !cleaned.isEmpty else { return nil }
        if isRelativeTime(cleaned) { return nil }
        if isPureStatusBadge(cleaned) { return nil }
        return cleaned
    }

    private static func isRejectedRowTitle(_ title: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count < 2 {
            return true
        }
        let hasLetterOrDigit = trimmed.unicodeScalars.contains { scalar in
            CharacterSet.alphanumerics.contains(scalar) || (scalar.value >= 0x4E00 && scalar.value <= 0x9FFF)
        }
        if !hasLetterOrDigit {
            return true
        }
        let hasLetterOrCJK = trimmed.unicodeScalars.contains { scalar in
            CharacterSet.letters.contains(scalar) || (scalar.value >= 0x4E00 && scalar.value <= 0x9FFF)
        }
        if !hasLetterOrCJK {
            return true
        }
        if matchSectionKind(trimmed) != nil {
            return true
        }
        let lower = stripTrailingCount(trimmed).lowercased()
        if staticChromeLabels.contains(lower) || staticChromeLabels.contains(trimmed.lowercased()) {
            return true
        }
        if isRelativeTime(trimmed) || isPureStatusBadge(trimmed) {
            return true
        }
        return false
    }

    // MARK: - Status Inference (Never Scans Conversation Title)

    private struct RowStatusInference {
        let status: AgentStatus
        let isUnread: Bool
        let pendingCommand: String?
    }

    private static func inferRowStatus(
        row: AXNodeSnapshot,
        subtree: [AXNodeSnapshot],
        extractedTitle: String,
        sectionKind: SectionKind?
    ) -> RowStatusInference {
        var sawWaiting = false
        var sawRunning = false
        var sawError = false
        var isUnread = false
        var pendingCommand: String?

        if let sectionKind {
            switch sectionKind {
            case .waiting:
                sawWaiting = true
            case .running:
                sawRunning = true
            case .unread:
                isUnread = true
            case .idle:
                break
            }
        }

        let normalizedTitle = normalizeTitleForMatching(extractedTitle)

        for node in subtree {
            if node.isBusy || node.role == "AXBusyIndicator" || node.role == "AXProgressIndicator" {
                sawRunning = true
            }

            let cls = node.domClassList.lowercased()
            if !cls.isEmpty {
                if containsAnyHint(cls, hints: waitingClassHints) { sawWaiting = true }
                if containsAnyHint(cls, hints: runningClassHints) { sawRunning = true }
                if containsAnyHint(cls, hints: unreadClassHints) { isUnread = true }
                if containsAnyHint(cls, hints: errorClassHints) { sawError = true }
            }

            let help = cleanSingleLine(node.help)
            if !help.isEmpty && normalizeTitleForMatching(help) != normalizedTitle {
                let lowerHelp = help.lowercased()
                if matchesBadge(lowerHelp, patterns: waitingBadgePatterns) {
                    sawWaiting = true
                    if pendingCommand == nil { pendingCommand = truncate(help, max: 120) }
                } else if matchesBadge(lowerHelp, patterns: runningBadgePatterns) {
                    sawRunning = true
                } else if matchesBadge(lowerHelp, patterns: unreadBadgePatterns) {
                    isUnread = true
                } else if matchesBadge(lowerHelp, patterns: errorBadgePatterns) {
                    sawError = true
                }
            }

            let desc = cleanSingleLine(node.description)
            if !desc.isEmpty && desc.count <= 40 && normalizeTitleForMatching(desc) != normalizedTitle {
                let lowerDesc = desc.lowercased()
                if matchesBadge(lowerDesc, patterns: waitingBadgePatterns) {
                    sawWaiting = true
                    if pendingCommand == nil { pendingCommand = truncate(desc, max: 120) }
                } else if matchesBadge(lowerDesc, patterns: runningBadgePatterns) {
                    sawRunning = true
                } else if matchesBadge(lowerDesc, patterns: unreadBadgePatterns) {
                    isUnread = true
                } else if matchesBadge(lowerDesc, patterns: errorBadgePatterns) {
                    sawError = true
                }
            }

            // Inspect only non-title child badge texts (<= 28 chars).
            if node.index != row.index {
                for raw in [node.value, node.title] {
                    let text = cleanSingleLine(raw)
                    guard !text.isEmpty, text.count <= 28 else { continue }
                    guard normalizeTitleForMatching(text) != normalizedTitle else { continue }
                    let lower = text.lowercased()
                    if matchesBadge(lower, patterns: waitingBadgePatterns) {
                        sawWaiting = true
                        if pendingCommand == nil { pendingCommand = truncate(text, max: 120) }
                    } else if matchesBadge(lower, patterns: runningBadgePatterns) {
                        sawRunning = true
                    } else if matchesBadge(lower, patterns: unreadBadgePatterns) {
                        isUnread = true
                    } else if matchesBadge(lower, patterns: errorBadgePatterns) {
                        sawError = true
                    }
                }
            }
        }

        let status: AgentStatus
        if sawWaiting {
            status = .waiting
        } else if sawRunning {
            status = .running
        } else if sawError {
            status = .error
        } else {
            status = .done
        }

        return RowStatusInference(
            status: status,
            isUnread: isUnread,
            pendingCommand: status == .waiting ? pendingCommand : nil
        )
    }

    // MARK: - Main Pane Inspection

    private struct MainPaneInfo {
        let status: AgentStatus?
        let pendingCommand: String?
    }

    private static func inspectMainPane(
        _ nodes: [AXNodeSnapshot],
        nodeByIndex: [Int: AXNodeSnapshot],
        childrenByParent: [Int: [Int]]
    ) -> MainPaneInfo {
        guard !nodes.isEmpty else {
            return MainPaneInfo(status: nil, pendingCommand: nil)
        }

        var hasDenyButton = false
        var hasChoiceInput = false
        var submitButton: AXNodeSnapshot?

        for node in nodes {
            if node.role == "AXRadioButton" || node.role == "AXCheckBox" {
                hasChoiceInput = true
            }
            guard node.role == "AXButton" else { continue }
            let label = shortButtonLabel(node)
            guard !label.isEmpty, label.count <= 32 else { continue }
            let lower = label.lowercased()
            if matchesExactOrWord(lower, patterns: denyButtonPatterns) {
                hasDenyButton = true
            }
            if lower == "submit" || lower == "提交" {
                submitButton = node
            }
        }

        for node in nodes where node.role == "AXButton" {
            let label = shortButtonLabel(node)
            guard !label.isEmpty, label.count <= 32 else { continue }
            let lower = label.lowercased()
            if matchesExactOrWord(lower, patterns: strongApprovalButtonPatterns) {
                let pending = extractPendingContext(near: node, nodeByIndex: nodeByIndex, childrenByParent: childrenByParent)
                return MainPaneInfo(status: .waiting, pendingCommand: pending)
            }
        }

        if let submitButton, (hasDenyButton || hasChoiceInput) {
            let pending = extractPendingContext(near: submitButton, nodeByIndex: nodeByIndex, childrenByParent: childrenByParent)
            return MainPaneInfo(status: .waiting, pendingCommand: pending)
        }

        for node in nodes {
            if node.isBusy || node.role == "AXBusyIndicator" || node.role == "AXProgressIndicator" {
                return MainPaneInfo(status: .running, pendingCommand: nil)
            }
            let cls = node.domClassList.lowercased()
            if cls.contains("animate-spin") || cls.contains("spin") {
                return MainPaneInfo(status: .running, pendingCommand: nil)
            }
            if node.role == "AXButton" {
                let label = shortButtonLabel(node)
                if !label.isEmpty, label.count <= 24, matchesExactOrWord(label.lowercased(), patterns: stopButtonPatterns) {
                    return MainPaneInfo(status: .running, pendingCommand: nil)
                }
            }
        }

        return MainPaneInfo(status: nil, pendingCommand: nil)
    }

    private static func extractPendingContext(
        near node: AXNodeSnapshot,
        nodeByIndex: [Int: AXNodeSnapshot],
        childrenByParent: [Int: [Int]]
    ) -> String? {
        var cursor = node.parentIndex
        var depth = 0
        while let parentIdx = cursor, depth < 3 {
            let siblings = collectSubtree(rootIndex: parentIdx, childrenByParent: childrenByParent, nodeByIndex: nodeByIndex)
            for candidate in siblings where candidate.role == "AXHeading" || candidate.role == "AXStaticText" {
                let text = cleanSingleLine(candidate.value.isEmpty ? candidate.title : candidate.value)
                if text.count >= 4, !isPureStatusBadge(text), !staticChromeLabels.contains(text.lowercased()) {
                    return truncate(text, max: 120)
                }
            }
            cursor = nodeByIndex[parentIdx]?.parentIndex
            depth += 1
        }
        let fallback = shortButtonLabel(node)
        return fallback.isEmpty ? nil : truncate(fallback, max: 120)
    }

    private static func extractMainPaneHeading(from nodes: [AXNodeSnapshot]) -> String? {
        let headings = nodes
            .filter { $0.role == "AXHeading" }
            .sorted { lhs, rhs in
                let ly = lhs.frame?.minY ?? 0
                let ry = rhs.frame?.minY ?? 0
                return ly < ry
            }
        for heading in headings {
            let raw = heading.title.isEmpty ? heading.value : heading.title
            let cleaned = cleanDisplayTitle(raw)
            if cleaned.count >= 2 && !staticChromeLabels.contains(cleaned.lowercased()) {
                return cleaned
            }
        }
        return nil
    }

    // MARK: - Deduplication & Matching

    private static func findBestMatchingConversation(
        in conversations: [DesktopConversationSnapshot],
        windowTitle: String,
        mainHeading: String?
    ) -> Int? {
        if let selectedIdx = conversations.firstIndex(where: { $0.isSelected }) {
            return selectedIdx
        }

        var targets: [String] = []
        if let mainHeading {
            let norm = normalizeTitleForMatching(mainHeading)
            if !norm.isEmpty && !staticChromeLabels.contains(norm) {
                targets.append(norm)
            }
        }
        let normWindow = normalizeTitleForMatching(windowTitle)
        if !normWindow.isEmpty && !staticChromeLabels.contains(normWindow) {
            targets.append(normWindow)
        }

        for target in targets {
            if let exactIdx = conversations.firstIndex(where: { normalizeTitleForMatching($0.title) == target }) {
                return exactIdx
            }
        }
        for target in targets where target.count >= 3 {
            if let partialIdx = conversations.firstIndex(where: {
                let candidate = normalizeTitleForMatching($0.title)
                return candidate.count >= 3 && (candidate.contains(target) || target.contains(candidate))
            }) {
                return partialIdx
            }
        }
        return nil
    }

    private static func deduplicate(_ items: [DesktopConversationSnapshot]) -> [DesktopConversationSnapshot] {
        var order: [String] = []
        var mergedById: [String: DesktopConversationSnapshot] = [:]

        for item in items {
            if let existing = mergedById[item.sessionId] {
                let status = maxPriorityStatus(existing.status, item.status)
                let pending = status == .waiting ? (existing.pendingCommand ?? item.pendingCommand) : nil
                let nodeIndex = existing.nodeIndex >= 0 ? existing.nodeIndex : item.nodeIndex
                let title = existing.title.count >= item.title.count ? existing.title : item.title
                mergedById[item.sessionId] = DesktopConversationSnapshot(
                    sessionId: item.sessionId,
                    title: title,
                    status: status,
                    isUnread: existing.isUnread || item.isUnread,
                    isSelected: existing.isSelected || item.isSelected,
                    isRemote: existing.isRemote || item.isRemote,
                    pendingCommand: pending,
                    deepLinkURL: existing.deepLinkURL ?? item.deepLinkURL,
                    nodeIndex: nodeIndex
                )
            } else {
                order.append(item.sessionId)
                mergedById[item.sessionId] = item
            }
        }

        return order.compactMap { mergedById[$0] }
    }

    private static func statusPriority(_ status: AgentStatus) -> Int {
        switch status {
        case .waiting: return 4
        case .running: return 3
        case .error: return 2
        case .done: return 1
        case .ended: return 0
        case .freeing: return 0
        }
    }

    private static func maxPriorityStatus(_ lhs: AgentStatus, _ rhs: AgentStatus) -> AgentStatus {
        statusPriority(lhs) >= statusPriority(rhs) ? lhs : rhs
    }

    // MARK: - Helpers

    private static func extractDeepLinkURL(from subtree: [AXNodeSnapshot]) -> String? {
        for node in subtree {
            let trimmed = node.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let lower = trimmed.lowercased()
            if lower.hasPrefix("https://antigravity.google.com") || lower.hasPrefix("antigravity://") {
                return trimmed
            }
        }
        return nil
    }

    private static func extractConversationId(from rawURL: String) -> String? {
        let range = NSRange(rawURL.startIndex..<rawURL.endIndex, in: rawURL)
        if let regex = urlConvIdRegex,
           let match = regex.firstMatch(in: rawURL, options: [], range: range),
           match.numberOfRanges > 1,
           let idRange = Range(match.range(at: 1), in: rawURL) {
            let candidate = String(rawURL[idRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !candidate.isEmpty && !reservedURLIds.contains(candidate.lowercased()) {
                if let uuid = firstUUID(in: candidate) {
                    return uuid
                }
                return candidate
            }
        }
        return firstUUID(in: rawURL)
    }

    private static func firstUUID(in text: String) -> String? {
        guard let regex = uuidRegex else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges > 1,
              let uuidRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[uuidRange]).lowercased()
    }

    private static func shortButtonLabel(_ node: AXNodeSnapshot) -> String {
        for raw in [node.title, node.description, node.value] {
            let cleaned = cleanSingleLine(raw)
            if !cleaned.isEmpty {
                return cleaned
            }
        }
        return ""
    }

    private static func cleanSingleLine(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripAppTitleSuffix(_ text: String) -> String {
        guard let regex = titleSuffixRegex else { return text }
        var current = text
        for _ in 0..<2 {
            let range = NSRange(current.startIndex..<current.endIndex, in: current)
            let updated = regex.stringByReplacingMatches(in: current, options: [], range: range, withTemplate: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if updated == current { break }
            current = updated
        }
        return current
    }

    private static func cleanDisplayTitle(_ raw: String) -> String {
        let single = stripAppTitleSuffix(cleanSingleLine(raw))
        return truncate(single, max: 60)
    }

    private static func truncate(_ text: String, max maxLength: Int) -> String {
        guard text.count > maxLength else { return text }
        let prefix = text.prefix(max(0, maxLength - 1))
        return String(prefix).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    private static func pickNonEmptyTitle(_ first: String?, _ second: String) -> String? {
        if let first {
            let trimmed = cleanDisplayTitle(first)
            if trimmed.count >= 2 && !staticChromeLabels.contains(trimmed.lowercased()) {
                return trimmed
            }
        }
        let cleanedSecond = cleanDisplayTitle(second)
        if cleanedSecond.count >= 2 && !staticChromeLabels.contains(cleanedSecond.lowercased()) {
            return cleanedSecond
        }
        return nil
    }

    private static func stripTrailingCount(_ text: String) -> String {
        guard let regex = trailingCountRegex else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isRelativeTime(_ text: String) -> Bool {
        guard let regex = relativeTimeRegex else { return false }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }

    private static func isPureStatusBadge(_ text: String) -> Bool {
        let lower = stripTrailingCount(text).lowercased()
        guard !lower.isEmpty, lower.count <= 24 else { return false }
        return waitingBadgePatterns.contains(lower)
            || runningBadgePatterns.contains(lower)
            || unreadBadgePatterns.contains(lower)
            || errorBadgePatterns.contains(lower)
            || lower == "done"
            || lower == "completed"
            || lower == "已完成"
    }

    private static func matchesBadge(_ lowerText: String, patterns: [String]) -> Bool {
        guard lowerText.count <= 32 else { return false }
        return patterns.contains { pattern in
            lowerText == pattern || containsWholeTerm(lowerText, term: pattern)
        }
    }

    private static func matchesExactOrWord(_ lowerText: String, patterns: [String]) -> Bool {
        patterns.contains { pattern in
            lowerText == pattern || containsWholeTerm(lowerText, term: pattern)
        }
    }

    private static func containsWholeTerm(_ text: String, term: String) -> Bool {
        let isASCII = term.unicodeScalars.allSatisfy { $0.isASCII }
        if !isASCII {
            return text.contains(term)
        }
        let escaped = NSRegularExpression.escapedPattern(for: term)
        guard let regex = try? NSRegularExpression(pattern: "\\b\(escaped)\\b", options: [.caseInsensitive]) else {
            return text.contains(term)
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }

    private static func containsAnyHint(_ lowerText: String, hints: [String]) -> Bool {
        guard !lowerText.isEmpty else { return false }
        return hints.contains { lowerText.contains($0) }
    }

    private static func fnv1a64Hex(_ input: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        let prime: UInt64 = 0x100000001b3
        for byte in input.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* prime
        }
        return String(format: "%016llx", hash)
    }
}
