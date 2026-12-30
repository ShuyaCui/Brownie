import Foundation
#if canImport(CoreFoundation)
import CoreFoundation
#endif

public enum HookOutput {
    private static let antigravityEmptyJSON = Data("{}\n".utf8)
    private static let antigravityAllowStopJSON = Data("{\"decision\":\"allow_stop\"}\n".utf8)
    private static let emptyData = Data()

    public static func stdoutBytes(source: AgentSource, eventName: String) -> Data {
        switch source {
        case .antigravity:
            if eventName == "Stop" {
                return antigravityAllowStopJSON
            }
            return antigravityEmptyJSON
        case .codex:
            return emptyData
        }
    }
}

public enum HookNormalizer {
    public static func normalize(
        source: AgentSource,
        eventName: String,
        stdinData: Data,
        clientApp: String? = nil,
        now: Date = Date()
    ) -> HookEvent? {
        guard !stdinData.isEmpty,
              let object = try? JSONSerialization.jsonObject(with: stdinData, options: []),
              let json = object as? [String: Any] else {
            return nil
        }

        switch source {
        case .antigravity:
            return normalizeAntigravity(eventName: eventName, json: json, clientApp: clientApp, now: now)
        case .codex:
            return normalizeCodex(eventName: eventName, json: json, clientApp: clientApp, now: now)
        }
    }

    // MARK: - Antigravity (camelCase protojson)

    private static let deepLinkKeys = [
        "deep_link_url",
        "deepLinkUrl",
        "deepLinkURL",
        "conversation_url",
        "conversationUrl"
    ]

    private static func normalizeAntigravity(
        eventName: String,
        json: [String: Any],
        clientApp: String?,
        now: Date
    ) -> HookEvent? {
        let effectiveEvent = nonEmpty(eventName) ?? firstNonEmptyString(in: json, keys: ["hookEventName"])
        guard let effectiveEvent = effectiveEvent else {
            return nil
        }

        let rawConversationId = firstNonEmptyString(in: json, keys: ["conversationId", "sessionId", "session_id"])
        let rootConversationId = firstNonEmptyString(in: json, keys: ["rootConversationId", "root_conversation_id"])
        let isSubagentEvent: Bool = {
            guard let rawConversationId, let rootConversationId else { return false }
            return rawConversationId != rootConversationId
        }()
        if isSubagentEvent {
            let toolCall = json["toolCall"] as? [String: Any]
            let toolName = toolCall.flatMap { firstNonEmptyString(in: $0, keys: ["name"]) }
                ?? firstNonEmptyString(in: json, keys: ["toolName", "tool_name"])
            guard (effectiveEvent == "PreToolUse" || effectiveEvent == "PostToolUse"),
                  toolName == "ask_question" else {
                return nil
            }
        }
        let explicitSessionId = isSubagentEvent ? rootConversationId : (rawConversationId ?? rootConversationId)
        let cwd = firstNonEmptyString(in: json, keys: ["cwd"])
            ?? firstNonEmptyStringInArray(in: json, key: "workspacePaths")
        let promptText = firstNonEmptyString(in: json, keys: ["lastUserInput", "prompt"])
        let transcriptPath = firstNonEmptyString(
            in: json,
            keys: ["transcriptPath", "transcript_path", "artifactDirectoryPath", "artifact_directory_path"]
        )
        let conversationTitle = firstNonEmptyString(
            in: json,
            keys: ["conversationTitle", "conversation_title", "sessionTitle", "session_title", "title"]
        )
        if BrownieIgnoreTag.matches(promptText, stripBootstrap: true)
            || BrownieIgnoreTag.matches(conversationTitle, stripBootstrap: false) {
            return nil
        }
        if let transcriptPath,
           ConversationTitleResolver.isAntigravityIgnoredTranscript(transcriptPath: transcriptPath) {
            return nil
        }
        let deepLinkURL = firstNonEmptyString(in: json, keys: deepLinkKeys)
        let isRemote = firstBool(in: json, keys: ["is_remote", "isRemote"]) ?? false

        let status: AgentStatus
        var shouldUpdateTitle = false
        var pendingCommand: String?
        var summary: String?

        switch effectiveEvent {
        case "PreInvocation":
            let invocationNum = firstInt(in: json, keys: ["invocationNum"]) ?? 0
            status = .running
            shouldUpdateTitle = (invocationNum == 0)

        case "PreToolUse":
            let toolCall = json["toolCall"] as? [String: Any]
            let toolName = toolCall.flatMap { firstNonEmptyString(in: $0, keys: ["name"]) }
                ?? firstNonEmptyString(in: json, keys: ["toolName", "tool_name"])
            guard toolName == "ask_question" else {
                return nil
            }
            status = .waiting
            let question = extractQuestionText(from: toolCall?["args"])
            pendingCommand = question ?? "ask_question"
            summary = question

        case "PostToolUse":
            let toolCall = json["toolCall"] as? [String: Any]
            let toolName = toolCall.flatMap { firstNonEmptyString(in: $0, keys: ["name"]) }
                ?? firstNonEmptyString(in: json, keys: ["toolName", "tool_name"])
            guard toolName == "ask_question" else {
                return nil
            }
            status = .running

        case "Stop":
            let terminationReason = firstNonEmptyString(in: json, keys: ["terminationReason"])
            let errorText = firstNonEmptyString(in: json, keys: ["error"])
            let fullyIdle = firstBool(in: json, keys: ["fullyIdle", "fully_idle"])
            let upperReason = terminationReason?.uppercased()
            if upperReason == "ERROR" {
                status = .error
                summary = errorText ?? terminationReason
            } else if upperReason == "USER_CANCELED" {
                status = .done
                summary = errorText
            } else if fullyIdle == false {
                status = .running
                summary = errorText
            } else {
                status = .done
                summary = errorText
            }

        default:
            return nil
        }

        guard let sessionId = resolveSessionId(
            explicit: explicitSessionId,
            source: .antigravity,
            cwd: cwd,
            hasContent: promptText != nil
                || pendingCommand != nil
                || summary != nil
                || (effectiveEvent == "Stop" && (json["terminationReason"] != nil || json["fullyIdle"] != nil || json["fully_idle"] != nil))
        ) else {
            return nil
        }

        return HookEvent(
            source: .antigravity,
            eventName: effectiveEvent,
            sessionId: sessionId,
            cwd: cwd,
            promptText: promptText,
            pendingCommand: pendingCommand,
            summary: summary,
            status: status,
            timestamp: now,
            shouldUpdateTitle: shouldUpdateTitle,
            clientApp: nonEmpty(clientApp),
            deepLinkURL: deepLinkURL,
            isRemote: isRemote,
            conversationTitle: conversationTitle,
            transcriptPath: transcriptPath
        )
    }

    // MARK: - Codex (defensive snake_case / camelCase / kebab-case)

    private static func normalizeCodex(
        eventName: String,
        json: [String: Any],
        clientApp: String?,
        now: Date
    ) -> HookEvent? {
        let effectiveEvent = nonEmpty(eventName)
            ?? firstNonEmptyString(in: json, keys: ["hook_event_name", "hookEventName", "event"])
        guard let effectiveEvent = effectiveEvent else {
            return nil
        }

        if firstBool(in: json, keys: ["is_subagent", "isSubagent"]) == true
            || firstNonEmptyString(in: json, keys: ["parent_thread_id", "parentThreadId", "attached_thread_parent_id"]) != nil {
            return nil
        }
        if let sourceDict = json["source"] as? [String: Any],
           (sourceDict["subagent"] != nil || sourceDict["internal"] != nil) {
            return nil
        }
        let sourceStr = json["source"] as? String
        let threadSourceStr = firstNonEmptyString(in: json, keys: ["thread_source", "threadSource"])
        if ConversationTitleResolver.isCodexSubagent(source: sourceStr, threadSource: threadSourceStr)
            || ConversationTitleResolver.isCodexInternalSource(source: sourceStr, threadSource: threadSourceStr) {
            return nil
        }

        let explicitSessionId = firstNonEmptyString(
            in: json,
            keys: ["session_id", "sessionId", "thread-id", "thread_id", "threadId"]
        )
        let cwd = firstNonEmptyString(in: json, keys: ["cwd", "working_directory", "workingDirectory"])
        if ConversationTitleResolver.isCodexInternalMemoryCwd(cwd) {
            return nil
        }
        let promptText = extractPromptText(
            from: json,
            keys: ["prompt", "last_user_prompt", "lastUserPrompt", "input-messages", "input_messages", "inputMessages"]
        )
        let transcriptPath = firstNonEmptyString(
            in: json,
            keys: ["transcript_path", "transcriptPath", "rollout_path", "rolloutPath"]
        )
        let conversationTitle = firstNonEmptyString(
            in: json,
            keys: ["thread_name", "threadName", "conversation_title", "conversationTitle", "session_title", "sessionTitle", "title"]
        )
        if ConversationTitleResolver.isCodexInternalPrompt(promptText)
            || ConversationTitleResolver.isCodexInternalPrompt(conversationTitle)
            || BrownieIgnoreTag.matches(promptText, stripBootstrap: true)
            || BrownieIgnoreTag.matches(conversationTitle, stripBootstrap: false) {
            return nil
        }
        if let transcriptPath {
            let expandedPath = (transcriptPath as NSString).expandingTildeInPath
            if FileManager.default.fileExists(atPath: expandedPath) {
                let transcriptURL = URL(fileURLWithPath: expandedPath)
                if ConversationTitleResolver.isCodexIgnoredRollout(at: transcriptURL)
                    || ConversationTitleResolver.isCodexInternalRollout(at: transcriptURL) {
                    return nil
                }
            }
        }
        let assistantSummary = firstNonEmptyString(
            in: json,
            keys: ["last_assistant_message", "last-assistant-message", "lastAssistantMessage", "summary", "message"]
        )
        let deepLinkURL = firstNonEmptyString(in: json, keys: deepLinkKeys)
        let isRemote = firstBool(in: json, keys: ["is_remote", "isRemote"]) ?? false

        let status: AgentStatus
        var shouldUpdateTitle = false
        var pendingCommand: String?
        var summary: String?

        switch effectiveEvent {
        case "UserPromptSubmit":
            status = .running
            shouldUpdateTitle = true

        case "PermissionRequest":
            status = .waiting
            pendingCommand = extractCodexCommand(from: json)
            summary = firstNonEmptyString(in: json, keys: ["reason", "message"])

        case "PostToolUse":
            status = .running

        case "Stop":
            status = .done
            summary = assistantSummary

        case "SessionEnd":
            status = .ended
            summary = assistantSummary

        default:
            return nil
        }

        guard let sessionId = resolveSessionId(
            explicit: explicitSessionId,
            source: .codex,
            cwd: cwd,
            hasContent: promptText != nil || pendingCommand != nil || summary != nil
        ) else {
            return nil
        }

        return HookEvent(
            source: .codex,
            eventName: effectiveEvent,
            sessionId: sessionId,
            cwd: cwd,
            promptText: promptText,
            pendingCommand: pendingCommand,
            summary: summary,
            status: status,
            timestamp: now,
            shouldUpdateTitle: shouldUpdateTitle,
            clientApp: nonEmpty(clientApp),
            deepLinkURL: deepLinkURL,
            isRemote: isRemote,
            conversationTitle: conversationTitle,
            transcriptPath: transcriptPath
        )
    }

    // MARK: - Helpers

    private static func resolveSessionId(
        explicit: String?,
        source: AgentSource,
        cwd: String?,
        hasContent: Bool
    ) -> String? {
        if let explicit = explicit {
            return explicit
        }
        guard hasContent else {
            return nil
        }
        if let cwd = cwd {
            return "\(source.rawValue):\(cwd)"
        }
        return "\(source.rawValue)-unknown"
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func firstNonEmptyString(in dict: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let str = dict[key] as? String, let trimmed = nonEmpty(str) {
                return trimmed
            }
        }
        return nil
    }

    private static func firstNonEmptyStringInArray(in dict: [String: Any], key: String) -> String? {
        guard let array = dict[key] as? [Any] else { return nil }
        for item in array {
            if let str = item as? String, let trimmed = nonEmpty(str) {
                return trimmed
            }
        }
        return nil
    }

    private static func firstBool(in dict: [String: Any], keys: [String]) -> Bool? {
        for key in keys {
            guard let raw = dict[key] else { continue }
            if raw is NSNull { continue }
            #if canImport(CoreFoundation)
            if let num = raw as? NSNumber {
                if CFGetTypeID(num) == CFBooleanGetTypeID() {
                    return num.boolValue
                }
                continue
            }
            #endif
            if type(of: raw) == Bool.self, let boolVal = raw as? Bool {
                return boolVal
            }
        }
        return nil
    }

    private static func firstInt(in dict: [String: Any], keys: [String]) -> Int? {
        for key in keys {
            guard let raw = dict[key] else { continue }
            if raw is Bool || raw is NSNull { continue }
            if let intVal = raw as? Int {
                return intVal
            }
            if let doubleVal = raw as? Double, let exact = Int(exactly: doubleVal) {
                return exact
            }
            if let strVal = raw as? String,
               let parsed = Int(strVal.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return parsed
            }
        }
        return nil
    }

    private static func extractPromptText(from dict: [String: Any], keys: [String]) -> String? {
        for key in keys {
            guard let value = dict[key] else { continue }
            if let str = value as? String, let trimmed = nonEmpty(str) {
                return trimmed
            }
            if let items = value as? [Any] {
                // Take the latest non-empty message when given an array (e.g., input-messages).
                for item in items.reversed() {
                    if let str = item as? String, let trimmed = nonEmpty(str) {
                        return trimmed
                    }
                    if let msg = item as? [String: Any],
                       let text = firstNonEmptyString(in: msg, keys: ["text", "content", "prompt"]) {
                        return text
                    }
                }
            }
        }
        return nil
    }

    private static func extractCodexCommand(from json: [String: Any]) -> String? {
        if let direct = firstNonEmptyString(in: json, keys: ["command"]) {
            return direct
        }

        let toolInput = (json["tool_input"] as? [String: Any])
            ?? (json["toolInput"] as? [String: Any])
        if let input = toolInput {
            if let cmd = firstNonEmptyString(
                in: input,
                keys: ["command", "cmd", "script", "path", "file_path", "filePath", "query"]
            ) {
                return cmd
            }
        }

        if let toolCall = (json["tool_call"] as? [String: Any]) ?? (json["toolCall"] as? [String: Any]),
           let args = toolCall["args"] as? [String: Any],
           let cmd = firstNonEmptyString(in: args, keys: ["command", "cmd", "script"]) {
            return cmd
        }

        return firstNonEmptyString(in: json, keys: ["tool_name", "toolName", "tool"])
    }

    private static func extractQuestionText(from rawArgs: Any?) -> String? {
        guard let rawArgs = rawArgs else { return nil }

        let argsDict: [String: Any]?
        if let dict = rawArgs as? [String: Any] {
            argsDict = dict
        } else if let str = rawArgs as? String,
                  let data = str.data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] {
            argsDict = parsed
        } else {
            return nil
        }

        guard let dict = argsDict else { return nil }
        if let direct = firstNonEmptyString(in: dict, keys: ["question", "prompt", "message", "title", "text"]) {
            return direct
        }

        if let questions = dict["questions"] as? [Any] {
            for item in questions {
                if let qDict = item as? [String: Any],
                   let text = firstNonEmptyString(in: qDict, keys: ["question", "prompt", "text", "title"]) {
                    return text
                }
                if let qStr = item as? String, let trimmed = nonEmpty(qStr) {
                    return trimmed
                }
            }
        }

        return nil
    }
}
