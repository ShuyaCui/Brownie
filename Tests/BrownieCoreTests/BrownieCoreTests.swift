import XCTest
import Foundation
#if canImport(SQLite3)
import SQLite3
#endif
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
@testable import BrownieCore

final class BrownieCoreTests: XCTestCase {
    // MARK: - TaskTitleExtractor

    func testTaskTitleExtractorNormalAndTruncation() {
        XCTAssertEqual(
            TaskTitleExtractor.extract(prompt: "修复登录页按钮对齐问题", cwd: "/tmp/repo", maxLength: 20),
            "修复登录页按钮对齐问题"
        )

        let longChinese = "实现一个新的本地 Unix Domain Socket 监听器和断线重连逻辑"
        let truncated = TaskTitleExtractor.extract(prompt: longChinese, cwd: nil, maxLength: 12)
        XCTAssertTrue(truncated.hasSuffix("…"))
        XCTAssertLessThanOrEqual(truncated.count, 12)

        let longEnglish = "Refactor the authentication middleware to support refresh tokens"
        let truncatedEnglish = TaskTitleExtractor.extract(prompt: longEnglish, cwd: nil, maxLength: 20)
        XCTAssertTrue(truncatedEnglish.hasSuffix("…"))
        XCTAssertLessThanOrEqual(truncatedEnglish.count, 20)
    }

    func testTaskTitleExtractorStripsMarkdownAndCodeBlocks() {
        let prompt = """
        ### Fix parser crash
        ```swift
        let x = 1
        print(x)
        ```
        - [x]   on   `empty`   input
        """
        XCTAssertEqual(
            TaskTitleExtractor.extract(prompt: prompt, cwd: "/repo", maxLength: 40),
            "Fix parser crash on empty input"
        )

        let unclosedFence = "Optimize query\n```sql\nSELECT * FROM users"
        XCTAssertEqual(
            TaskTitleExtractor.extract(prompt: unclosedFence, cwd: "/repo", maxLength: 30),
            "Optimize query"
        )

        let orderedAndQuote = "> 1. Update README"
        XCTAssertEqual(
            TaskTitleExtractor.extract(prompt: orderedAndQuote, cwd: "/repo", maxLength: 30),
            "Update README"
        )
    }

    func testTaskTitleExtractorFallbacks() {
        XCTAssertEqual(
            TaskTitleExtractor.extract(prompt: "```js\nconsole.log(1)\n```", cwd: "/Users/dev/Brownie/", maxLength: 20),
            "Brownie"
        )
        XCTAssertEqual(
            TaskTitleExtractor.extract(prompt: "   \n- [ ]  ", cwd: "/Users/dev/my-app", maxLength: 20),
            "my-app"
        )
        XCTAssertEqual(
            TaskTitleExtractor.extract(prompt: nil, cwd: "/", maxLength: 20),
            "新任务"
        )
        XCTAssertEqual(
            TaskTitleExtractor.extract(prompt: "", cwd: nil, maxLength: 20),
            "新任务"
        )
    }

    // MARK: - HookNormalizer (Antigravity)

    func testAntigravityPreInvocationInitialAndHeartbeat() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let firstData = Data("""
        {
          "conversationId": "ag-1",
          "cwd": "/work/brownie",
          "lastUserInput": "实现菜单栏图标",
          "hookEventName": "PreInvocation",
          "invocationNum": 0
        }
        """.utf8)

        let first = HookNormalizer.normalize(
            source: .antigravity,
            eventName: "PreInvocation",
            stdinData: firstData,
            now: now
        )
        XCTAssertEqual(first?.source, .antigravity)
        XCTAssertEqual(first?.sessionId, "ag-1")
        XCTAssertEqual(first?.cwd, "/work/brownie")
        XCTAssertEqual(first?.promptText, "实现菜单栏图标")
        XCTAssertEqual(first?.status, .running)
        XCTAssertEqual(first?.shouldUpdateTitle, true)
        XCTAssertEqual(first?.timestamp, now)

        let heartbeatData = Data("""
        {
          "conversationId": "ag-1",
          "cwd": "/work/brownie",
          "lastUserInput": "实现菜单栏图标",
          "invocationNum": 3
        }
        """.utf8)
        let heartbeat = HookNormalizer.normalize(
            source: .antigravity,
            eventName: "PreInvocation",
            stdinData: heartbeatData,
            now: now
        )
        XCTAssertEqual(heartbeat?.status, .running)
        XCTAssertEqual(heartbeat?.shouldUpdateTitle, false)
    }

    func testAntigravityToolUseAndStop() {
        let askData = Data("""
        {
          "conversationId": "ag-2",
          "workspacePaths": ["/work/app"],
          "toolCall": {
            "name": "ask_question",
            "args": {
              "questions": [
                { "question": "是否允许删除临时文件？" }
              ]
            }
          }
        }
        """.utf8)
        let waiting = HookNormalizer.normalize(source: .antigravity, eventName: "PreToolUse", stdinData: askData)
        XCTAssertEqual(waiting?.status, .waiting)
        XCTAssertEqual(waiting?.cwd, "/work/app")
        XCTAssertEqual(waiting?.pendingCommand, "是否允许删除临时文件？")
        XCTAssertEqual(waiting?.summary, "是否允许删除临时文件？")

        let directQuestionData = Data("""
        {
          "conversationId": "ag-2",
          "toolCall": {
            "name": "ask_question",
            "args": { "question": "选择发布渠道？" }
          }
        }
        """.utf8)
        let directWaiting = HookNormalizer.normalize(
            source: .antigravity,
            eventName: "PreToolUse",
            stdinData: directQuestionData
        )
        XCTAssertEqual(directWaiting?.status, .waiting)
        XCTAssertEqual(directWaiting?.pendingCommand, "选择发布渠道？")

        let nonAskData = Data("""
        {
          "conversationId": "ag-2",
          "toolCall": { "name": "view_file", "args": {} }
        }
        """.utf8)
        XCTAssertNil(HookNormalizer.normalize(source: .antigravity, eventName: "PreToolUse", stdinData: nonAskData))
        XCTAssertNil(HookNormalizer.normalize(source: .antigravity, eventName: "PostToolUse", stdinData: nonAskData))

        let resumed = HookNormalizer.normalize(source: .antigravity, eventName: "PostToolUse", stdinData: askData)
        XCTAssertEqual(resumed?.status, .running)

        let errorStopData = Data("""
        {
          "conversationId": "ag-2",
          "terminationReason": "ERROR",
          "error": "rate limited"
        }
        """.utf8)
        let errorEvent = HookNormalizer.normalize(source: .antigravity, eventName: "Stop", stdinData: errorStopData)
        XCTAssertEqual(errorEvent?.status, .error)
        XCTAssertEqual(errorEvent?.summary, "rate limited")

        let doneStopData = Data("""
        {
          "conversationId": "ag-2",
          "terminationReason": "NO_TOOL_CALL",
          "fullyIdle": true
        }
        """.utf8)
        let doneEvent = HookNormalizer.normalize(source: .antigravity, eventName: "Stop", stdinData: doneStopData)
        XCTAssertEqual(doneEvent?.status, .done)
    }

    // MARK: - HookNormalizer (Codex + aliases + malformed)

    func testCodexEventsAndAliases() {
        let submitData = Data("""
        {
          "thread-id": "cx-1",
          "cwd": "/repo",
          "input-messages": ["旧消息", "优化定价页布局"]
        }
        """.utf8)
        let submit = HookNormalizer.normalize(source: .codex, eventName: "UserPromptSubmit", stdinData: submitData)
        XCTAssertEqual(submit?.sessionId, "cx-1")
        XCTAssertEqual(submit?.promptText, "优化定价页布局")
        XCTAssertEqual(submit?.status, .running)
        XCTAssertEqual(submit?.shouldUpdateTitle, true)

        let permissionData = Data("""
        {
          "sessionId": "cx-1",
          "cwd": "/repo",
          "last_user_prompt": "跑支付集成测试",
          "tool_name": "Bash",
          "tool_input": { "command": "pnpm test:integration" }
        }
        """.utf8)
        let permission = HookNormalizer.normalize(source: .codex, eventName: "PermissionRequest", stdinData: permissionData)
        XCTAssertEqual(permission?.status, .waiting)
        XCTAssertEqual(permission?.shouldUpdateTitle, false)
        XCTAssertEqual(permission?.promptText, "跑支付集成测试")
        XCTAssertEqual(permission?.pendingCommand, "pnpm test:integration")

        let postToolData = Data("""
        { "session_id": "cx-1", "toolName": "Bash" }
        """.utf8)
        let postTool = HookNormalizer.normalize(source: .codex, eventName: "PostToolUse", stdinData: postToolData)
        XCTAssertEqual(postTool?.status, .running)

        let stopData = Data("""
        { "session_id": "cx-1", "last-assistant-message": "All tests passed." }
        """.utf8)
        let stop = HookNormalizer.normalize(source: .codex, eventName: "Stop", stdinData: stopData)
        XCTAssertEqual(stop?.status, .done)
        XCTAssertEqual(stop?.summary, "All tests passed.")

        let endData = Data("""
        { "session_id": "cx-1", "last_assistant_message": "Session closed" }
        """.utf8)
        let ended = HookNormalizer.normalize(source: .codex, eventName: "SessionEnd", stdinData: endData)
        XCTAssertEqual(ended?.status, .ended)
        XCTAssertEqual(ended?.summary, "Session closed")
    }

    func testMalformedPayloadsReturnNil() {
        XCTAssertNil(HookNormalizer.normalize(source: .codex, eventName: "Stop", stdinData: Data()))
        XCTAssertNil(HookNormalizer.normalize(source: .codex, eventName: "Stop", stdinData: Data("{bad".utf8)))
        XCTAssertNil(HookNormalizer.normalize(source: .antigravity, eventName: "PreInvocation", stdinData: Data("[1,2]".utf8)))
        XCTAssertNil(HookNormalizer.normalize(source: .antigravity, eventName: "UnknownEvent", stdinData: Data("{\"conversationId\":\"1\"}".utf8)))
        XCTAssertNil(HookNormalizer.normalize(source: .codex, eventName: "Stop", stdinData: Data("{}".utf8)))
    }

    // MARK: - HookOutput Exact Bytes

    func testHookOutputExactBytes() {
        XCTAssertEqual(
            HookOutput.stdoutBytes(source: .antigravity, eventName: "PreInvocation"),
            Data("{}\n".utf8)
        )
        XCTAssertEqual(
            HookOutput.stdoutBytes(source: .antigravity, eventName: "PreToolUse"),
            Data("{}\n".utf8)
        )
        XCTAssertEqual(
            HookOutput.stdoutBytes(source: .antigravity, eventName: "PostToolUse"),
            Data("{}\n".utf8)
        )
        XCTAssertEqual(
            HookOutput.stdoutBytes(source: .antigravity, eventName: "Stop"),
            Data("{\"decision\":\"allow_stop\"}\n".utf8)
        )

        for event in ["UserPromptSubmit", "PermissionRequest", "PostToolUse", "Stop", "SessionEnd"] {
            let output = HookOutput.stdoutBytes(source: .codex, eventName: event)
            XCTAssertTrue(output.isEmpty, "Codex \(event) stdout must be 0 bytes")
        }
    }

    // MARK: - HookConfigInstaller

    func testAntigravityConfigInstallerBackupMergeIdempotencyUninstall() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let configURL = dir.appendingPathComponent("hooks.json")
        let backupURL = dir.appendingPathComponent("hooks.json.brownie.bak")
        let original = Data("{\"existingTool\":{\"Stop\":[{\"command\":\"echo hi\"}]}}\n".utf8)
        try original.write(to: configURL)

        let binaryPath = "/Applications/My Brownie.app/Contents/Helpers/brownie-hook"
        try HookConfigInstaller.installAntigravity(hookBinaryPath: binaryPath, configURL: configURL)

        XCTAssertTrue(HookConfigInstaller.isAntigravityInstalled(configURL: configURL))
        XCTAssertEqual(try Data(contentsOf: backupURL), original)

        let afterFirst = try loadJSON(configURL)
        XCTAssertNotNil(afterFirst["existingTool"])
        let brownie = afterFirst["brownie"] as? [String: Any]
        XCTAssertNotNil(brownie?["PreInvocation"])
        XCTAssertNotNil(brownie?["PreToolUse"])
        XCTAssertNotNil(brownie?["PostToolUse"])
        XCTAssertNotNil(brownie?["Stop"])

        let preInv = (brownie?["PreInvocation"] as? [[String: Any]])?.first
        let command = preInv?["command"] as? String
        XCTAssertEqual(command, "'\(binaryPath)' --source antigravity --event PreInvocation")
        XCTAssertEqual(preInv?["timeout"] as? Int, 5)

        let preTool = (brownie?["PreToolUse"] as? [[String: Any]])?.first
        XCTAssertEqual(preTool?["matcher"] as? String, "ask_question")

        // Re-install must be idempotent and must NOT overwrite the initial backup.
        try HookConfigInstaller.installAntigravity(hookBinaryPath: binaryPath, configURL: configURL)
        XCTAssertEqual(try Data(contentsOf: backupURL), original)

        try HookConfigInstaller.uninstallAntigravity(configURL: configURL)
        XCTAssertFalse(HookConfigInstaller.isAntigravityInstalled(configURL: configURL))
        let afterUninstall = try loadJSON(configURL)
        XCTAssertNil(afterUninstall["brownie"])
        XCTAssertNotNil(afterUninstall["existingTool"])
    }

    func testCodexConfigInstallerBackupMergeIdempotencyUninstall() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let configURL = dir.appendingPathComponent("hooks.json")
        let backupURL = dir.appendingPathComponent("hooks.json.brownie.bak")
        let original = Data("""
        {
          "otherKey": true,
          "hooks": {
            "Stop": [
              {
                "hooks": [
                  { "type": "command", "command": "/usr/local/bin/user-stop-hook" }
                ]
              }
            ],
            "CustomEvent": [
              { "command": "echo custom" }
            ]
          }
        }
        """.utf8)
        try original.write(to: configURL)

        let binaryPath = "/opt/brownie/brownie-hook"
        try HookConfigInstaller.installCodex(hookBinaryPath: binaryPath, configURL: configURL)
        XCTAssertTrue(HookConfigInstaller.isCodexInstalled(configURL: configURL))
        XCTAssertEqual(try Data(contentsOf: backupURL), original)

        // Idempotent second install: Stop should still have exactly 2 entries (user + brownie).
        try HookConfigInstaller.installCodex(hookBinaryPath: binaryPath, configURL: configURL)
        let installedRoot = try loadJSON(configURL)
        XCTAssertEqual(installedRoot["description"] as? String, "Brownie status companion")
        let installedHooks = installedRoot["hooks"] as? [String: Any]
        let stopEntries = installedHooks?["Stop"] as? [[String: Any]]
        XCTAssertEqual(stopEntries?.count, 2)
        let brownieStopHook = stopEntries?.last?["hooks"] as? [[String: Any]]
        XCTAssertEqual(brownieStopHook?.first?["timeout"] as? Int, 5)
        XCTAssertEqual(brownieStopHook?.first?["statusMessage"] as? String, "Brownie 状态同步")
        for event in ["UserPromptSubmit", "PermissionRequest", "PostToolUse"] {
            let entries = installedHooks?[event] as? [[String: Any]]
            let hook = entries?.last?["hooks"] as? [[String: Any]]
            XCTAssertEqual(hook?.first?["statusMessage"] as? String, "Brownie 状态同步")
        }
        let sessionEndEntries = installedHooks?["SessionEnd"] as? [[String: Any]]
        let brownieSessionEndHook = sessionEndEntries?.last?["hooks"] as? [[String: Any]]
        XCTAssertEqual(brownieSessionEndHook?.first?["timeout"] as? Int, 3)
        XCTAssertNil(brownieSessionEndHook?.first?["statusMessage"])
        XCTAssertEqual(installedRoot["otherKey"] as? Bool, true)
        XCTAssertNotNil(installedHooks?["CustomEvent"])

        try HookConfigInstaller.uninstallCodex(configURL: configURL)
        XCTAssertFalse(HookConfigInstaller.isCodexInstalled(configURL: configURL))
        let afterUninstall = try loadJSON(configURL)
        XCTAssertEqual(afterUninstall["otherKey"] as? Bool, true)
        let remainingHooks = afterUninstall["hooks"] as? [String: Any]
        let remainingStop = remainingHooks?["Stop"] as? [Any]
        XCTAssertEqual(remainingStop?.count, 1)
        XCTAssertNil(remainingHooks?["PermissionRequest"])
        XCTAssertNotNil(remainingHooks?["CustomEvent"])
    }

    func testConfigInstallerRejectsMalformedExistingFile() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let configURL = dir.appendingPathComponent("hooks.json")
        let broken = Data("{not valid json".utf8)
        try broken.write(to: configURL)

        XCTAssertThrowsError(try HookConfigInstaller.installCodex(hookBinaryPath: "/bin/brownie-hook", configURL: configURL))
        XCTAssertEqual(try Data(contentsOf: configURL), broken)
    }

    // MARK: - SocketProtocol

    func testSocketProtocolRoundTripAndValidation() throws {
        let timestamp = Date(timeIntervalSince1970: 1_700_000_123)
        let event = HookEvent(
            source: .codex,
            eventName: "PermissionRequest",
            sessionId: "cx-42",
            cwd: "/Users/dev/project",
            promptText: "Run tests",
            pendingCommand: "swift test",
            summary: "Needs approval",
            status: .waiting,
            timestamp: timestamp,
            shouldUpdateTitle: false
        )

        let encoded = try XCTUnwrap(SocketProtocol.encode(event))
        XCTAssertEqual(encoded.last, 0x0A)
        XCTAssertLessThanOrEqual(encoded.count, SocketProtocol.maxFrameBytes)

        let decoded = try XCTUnwrap(SocketProtocol.decode(encoded))
        XCTAssertEqual(decoded, event)

        XCTAssertNil(SocketProtocol.decode(Data()))
        XCTAssertNil(SocketProtocol.decode(Data("\n".utf8)))
        XCTAssertNil(SocketProtocol.decode(Data("{broken\n".utf8)))

        let oversizedPayload = Data(repeating: 0x61, count: SocketProtocol.maxFrameBytes + 1)
        XCTAssertNil(SocketProtocol.decode(oversizedPayload))

        let hugeEvent = HookEvent(
            source: .antigravity,
            eventName: "PreInvocation",
            sessionId: "big",
            promptText: String(repeating: "a", count: SocketProtocol.maxFrameBytes),
            status: .running,
            timestamp: timestamp
        )
        XCTAssertNil(SocketProtocol.encode(hugeEvent))

        XCTAssertTrue(SocketProtocol.validateSunPath("/Users/a/.brownie/b.sock"))
        XCTAssertFalse(SocketProtocol.validateSunPath(""))
        XCTAssertFalse(SocketProtocol.validateSunPath("/tmp/a\0b.sock"))
        let maxSunPath = MemoryLayout.size(ofValue: sockaddr_un().sun_path)
        XCTAssertFalse(SocketProtocol.validateSunPath(String(repeating: "x", count: maxSunPath)))
    }

    func testEnsureSocketDirectoryAndFailOpenSend() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let socketDir = dir.appendingPathComponent(".brownie")
        try SocketProtocol.ensureSocketDirectory(at: socketDir)
        let attrs = try FileManager.default.attributesOfItem(atPath: socketDir.path)
        let perms = attrs[.posixPermissions] as? Int
        XCTAssertEqual(perms, 0o700)

        let event = HookEvent(
            source: .antigravity,
            eventName: "PreInvocation",
            sessionId: "offline",
            status: .running
        )
        let missingSocket = socketDir.appendingPathComponent("missing.sock").path
        XCTAssertFalse(SocketClient.send(event: event, socketPath: missingSocket, timeoutMs: 25))
    }

    // MARK: - Models Defaults Round-Trip

    func testPersistedStateRoundTripAndDefaults() throws {
        let decodedDefaults = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        XCTAssertTrue(decodedDefaults.codexEnabled)
        XCTAssertTrue(decodedDefaults.antigravityEnabled)
        XCTAssertFalse(decodedDefaults.codexHasReceivedEvent)
        XCTAssertTrue(decodedDefaults.sfxEnabled)
        XCTAssertFalse(decodedDefaults.bgmEnabled)
        XCTAssertEqual(decodedDefaults.bgmMode, .builtin)
        XCTAssertNil(decodedDefaults.localOSTPath)
        XCTAssertNil(decodedDefaults.localOSTBookmarkData)
        XCTAssertEqual(decodedDefaults.doneNotificationMinSeconds, 20)
        XCTAssertTrue(decodedDefaults.isFloatingPinned)
        XCTAssertFalse(decodedDefaults.isMiniCollapsed)
        XCTAssertNil(decodedDefaults.floatingWindowX)
        XCTAssertNil(decodedDefaults.floatingWindowY)
        XCTAssertNil(decodedDefaults.floatingWindowWidth)
        XCTAssertNil(decodedDefaults.floatingWindowHeight)

        let customSizeSettings = AppSettings(
            floatingWindowX: 120,
            floatingWindowY: 240,
            floatingWindowWidth: 480,
            floatingWindowHeight: 540
        )
        let customSizeData = try JSONEncoder().encode(customSizeSettings)
        let decodedCustomSize = try JSONDecoder().decode(AppSettings.self, from: customSizeData)
        XCTAssertEqual(decodedCustomSize.floatingWindowWidth, 480)
        XCTAssertEqual(decodedCustomSize.floatingWindowHeight, 540)

        let note = StickyNote(scope: "global", text: "Check PR comments", createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        let session = SessionRecord(
            id: "s-1",
            source: .antigravity,
            title: "Build hook CLI",
            cwd: "/tmp/brownie",
            targetApp: "Antigravity",
            status: .done,
            startedAt: Date(timeIntervalSince1970: 1_700_000_000),
            lastEventAt: Date(timeIntervalSince1970: 1_700_000_030),
            diffFiles: [DiffFileStat(path: "Sources/BrownieHook/main.swift", added: 80, deleted: 5)],
            totalAdded: 80,
            totalDeleted: 5
        )
        let state = PersistedState(
            sessions: [session],
            notes: [note],
            freedTodayCount: 3,
            freedCountDayKey: "2026-12-24",
            settings: decodedDefaults,
            activeFocusSessionId: "s-1",
            returnStack: ReturnBreadcrumbStack(items: ["s-0"])
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let encoded = try encoder.encode(state)
        let decoded = try decoder.decode(PersistedState.self, from: encoded)
        XCTAssertEqual(decoded, state)

        // Backward compatibility: older state.json missing activeFocusSessionId and returnStack
        let legacyDecoded = try decoder.decode(PersistedState.self, from: Data("{\"freedTodayCount\":2}".utf8))
        XCTAssertEqual(legacyDecoded.freedTodayCount, 2)
        XCTAssertNil(legacyDecoded.activeFocusSessionId)
        XCTAssertTrue(legacyDecoded.returnStack.isEmpty)
    }

    // MARK: - ReturnBreadcrumbStack

    func testReturnBreadcrumbStackBehavior() {
        var stack = ReturnBreadcrumbStack(maxDepth: 3)
        let active: Set<String> = ["A", "B", "C", "D"]

        // Jump A -> B pushes A
        stack.recordInterruption(previousFocusId: "A", jumpingTo: "B", activeSessionIds: active)
        XCTAssertEqual(stack.top, "A")
        XCTAssertEqual(stack.items, ["A"])

        // Jump B -> C pushes B above A
        stack.recordInterruption(previousFocusId: "B", jumpingTo: "C", activeSessionIds: active)
        XCTAssertEqual(stack.top, "B")
        XCTAssertEqual(stack.items, ["A", "B"])

        // Jumping back to A removes duplicate A and pushes C
        stack.recordInterruption(previousFocusId: "C", jumpingTo: "A", activeSessionIds: active)
        XCTAssertEqual(stack.items, ["B", "C"])

        // Pop returns C then B
        XCTAssertEqual(stack.pop(), "C")
        XCTAssertEqual(stack.pop(), "B")
        XCTAssertNil(stack.pop())

        // Archiving prunes removed sessions
        stack.push("A")
        stack.push("B")
        stack.push("C")
        stack.push("D")
        // Max depth 3 keeps B, C, D
        XCTAssertEqual(stack.items, ["B", "C", "D"])

        stack.prune(keeping: ["B", "D"])
        XCTAssertEqual(stack.items, ["B", "D"])
        XCTAssertEqual(stack.top, "D")
    }

    // MARK: - DeepLinkBuilder & Backward Compatibility

    func testDeepLinkBuilderAndClientAppDetection() throws {
        // Codex Desktop UUID -> codex://threads/<uuid>
        let codexURL = DeepLinkBuilder.resolveURL(
            source: .codex,
            sessionId: "0194f123-abcd-7000-8000-123456789abc",
            targetApp: nil,
            explicitURL: nil
        )
        XCTAssertEqual(codexURL?.absoluteString, "codex://threads/0194f123-abcd-7000-8000-123456789abc")

        let codexExplicitAppURL = DeepLinkBuilder.resolveURL(
            source: .codex,
            sessionId: "thr_123",
            targetApp: "com.openai.codex",
            explicitURL: nil
        )
        XCTAssertEqual(codexExplicitAppURL?.absoluteString, "codex://threads/thr_123")

        // Codex CLI inside terminal/IDE -> nil (falls back to activating terminal)
        XCTAssertNil(
            DeepLinkBuilder.resolveURL(
                source: .codex,
                sessionId: "0194f123-abcd-7000-8000-123456789abc",
                targetApp: "Ghostty",
                explicitURL: nil
            )
        )

        // Fallback/demo IDs -> nil
        XCTAssertNil(
            DeepLinkBuilder.resolveURL(
                source: .codex,
                sessionId: "codex:/tmp/repo",
                targetApp: nil,
                explicitURL: nil
            )
        )
        XCTAssertNil(
            DeepLinkBuilder.resolveURL(
                source: .codex,
                sessionId: "demo-brownie-test",
                targetApp: nil,
                explicitURL: nil
            )
        )

        // Explicit https URL returned verbatim (and disallowed schemes ignored)
        let webURL = DeepLinkBuilder.resolveURL(
            source: .antigravity,
            sessionId: "ag-remote-1",
            targetApp: nil,
            explicitURL: "https://antigravity.google.com/r/abc?p=c%2F123"
        )
        XCTAssertEqual(webURL?.absoluteString, "https://antigravity.google.com/r/abc?p=c%2F123")

        XCTAssertNil(
            DeepLinkBuilder.resolveURL(
                source: .antigravity,
                sessionId: "ag-1",
                targetApp: nil,
                explicitURL: "file:///etc/passwd"
            )
        )

        // Environment detection
        XCTAssertEqual(DeepLinkBuilder.detectClientApp(fromEnvironment: ["TERM_PROGRAM": "ghostty"]), "Ghostty")
        XCTAssertEqual(DeepLinkBuilder.detectClientApp(fromEnvironment: ["TERM_PROGRAM": "iTerm.app"]), "iTerm2")
        XCTAssertEqual(DeepLinkBuilder.detectClientApp(fromEnvironment: ["TERM_PROGRAM": "WarpTerminal"]), "Warp")
        XCTAssertEqual(DeepLinkBuilder.detectClientApp(fromEnvironment: ["TERM_PROGRAM": "Apple_Terminal"]), "Terminal")
        XCTAssertEqual(DeepLinkBuilder.detectClientApp(fromEnvironment: ["TERM_PROGRAM": "vscode"]), "Visual Studio Code")
        XCTAssertEqual(DeepLinkBuilder.detectClientApp(fromEnvironment: ["TERM_PROGRAM": "cursor"]), "Cursor")
        XCTAssertEqual(DeepLinkBuilder.detectClientApp(fromEnvironment: ["LC_TERMINAL": "iTerm2"]), "iTerm2")
        XCTAssertNil(DeepLinkBuilder.detectClientApp(fromEnvironment: [:]))
        XCTAssertNil(DeepLinkBuilder.detectClientApp(fromEnvironment: ["TERM_PROGRAM": "unknown-term"]))

        // HookNormalizer passes clientApp and extracts deepLinkURL
        let payload = Data("""
        {
          "conversationId": "ag-cloud-1",
          "lastUserInput": "Check remote build",
          "conversation_url": "https://antigravity.google.com/r/devbox?p=c%2Fag-cloud-1"
        }
        """.utf8)
        let normalized = HookNormalizer.normalize(
            source: .antigravity,
            eventName: "PreInvocation",
            stdinData: payload,
            clientApp: "Ghostty"
        )
        XCTAssertEqual(normalized?.clientApp, "Ghostty")
        XCTAssertEqual(normalized?.deepLinkURL, "https://antigravity.google.com/r/devbox?p=c%2Fag-cloud-1")

        // Backward-compatible Codable decode without clientApp / deepLinkURL
        let legacyEventJSON = Data("""
        {
          "source": "codex",
          "eventName": "Stop",
          "sessionId": "legacy-1",
          "status": "done",
          "timestamp": 1700000000,
          "shouldUpdateTitle": false
        }
        """.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let decodedEvent = try decoder.decode(HookEvent.self, from: legacyEventJSON)
        XCTAssertNil(decodedEvent.clientApp)
        XCTAssertNil(decodedEvent.deepLinkURL)

        let legacySessionJSON = Data("""
        {
          "id": "legacy-s1",
          "source": "codex",
          "title": "Old task",
          "isTitleCustom": false,
          "status": "done",
          "startedAt": 1700000000,
          "lastEventAt": 1700000005,
          "diffFiles": [],
          "totalAdded": 0,
          "totalDeleted": 0,
          "isArchived": false
        }
        """.utf8)
        let decodedSession = try decoder.decode(SessionRecord.self, from: legacySessionJSON)
        XCTAssertNil(decodedSession.deepLinkURL)
    }

    // MARK: - BridgeProtocol

    func testBridgeProtocolAuthParsingAndPayloads() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        // BridgeConfig.loadOrCreate creates 32-char lowercase hex token with 0700 dir / 0600 file and reloads identically.
        let bridgeDir = dir.appendingPathComponent(".brownie")
        let configURL = bridgeDir.appendingPathComponent("bridge.json")
        let created = BridgeConfig.loadOrCreate(at: configURL, preferredPort: 47821)
        XCTAssertEqual(created.port, 47821)
        XCTAssertEqual(created.token.count, 32)
        XCTAssertTrue(created.token.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) })

        let dirAttrs = try FileManager.default.attributesOfItem(atPath: bridgeDir.path)
        XCTAssertEqual(dirAttrs[.posixPermissions] as? Int, 0o700)
        let fileAttrs = try FileManager.default.attributesOfItem(atPath: configURL.path)
        XCTAssertEqual(fileAttrs[.posixPermissions] as? Int, 0o600)

        let reloaded = BridgeConfig.loadOrCreate(at: configURL, preferredPort: 50000)
        XCTAssertEqual(reloaded, created)

        // BridgeHTTPRequest.isCompleteHTTPRequest & parse
        let body = Data("{\"status\":\"running\"}".utf8)
        let partialHeaders = Data("POST /v1/event HTTP/1.1\r\nHost: 127.0.0.1".utf8)
        XCTAssertFalse(BridgeHTTPRequest.isCompleteHTTPRequest(partialHeaders))
        XCTAssertNil(BridgeHTTPRequest.parse(partialHeaders))

        let partialBody = Data("POST /v1/event HTTP/1.1\r\nContent-Length: \(body.count)\r\n\r\n{\"status\":".utf8)
        XCTAssertFalse(BridgeHTTPRequest.isCompleteHTTPRequest(partialBody))
        XCTAssertNil(BridgeHTTPRequest.parse(partialBody))

        var fullPost = Data("POST /v1/event?from=ext HTTP/1.1\r\nHost: 127.0.0.1:47821\r\nX-Brownie-Token: \(created.token)\r\nContent-Length: \(body.count)\r\n\r\n".utf8)
        fullPost.append(body)
        XCTAssertTrue(BridgeHTTPRequest.isCompleteHTTPRequest(fullPost))
        let parsedPost = try XCTUnwrap(BridgeHTTPRequest.parse(fullPost))
        XCTAssertEqual(parsedPost.method, "POST")
        XCTAssertEqual(parsedPost.path, "/v1/event")
        XCTAssertEqual(parsedPost.headers["x-brownie-token"], created.token)
        XCTAssertEqual(parsedPost.body, body)

        let healthReqRaw = Data("GET /v1/health?ping=1 HTTP/1.1\r\nHost: localhost\r\nOrigin: https://antigravity.google.com\r\n\r\n".utf8)
        XCTAssertTrue(BridgeHTTPRequest.isCompleteHTTPRequest(healthReqRaw))
        let healthReq = try XCTUnwrap(BridgeHTTPRequest.parse(healthReqRaw))
        XCTAssertEqual(healthReq.method, "GET")
        XCTAssertEqual(healthReq.path, "/v1/health")
        XCTAssertTrue(healthReq.body.isEmpty)

        let oversizedRaw = Data("POST /v1/event HTTP/1.1\r\nContent-Length: \(BridgeHTTPRequest.maxBodyBytes + 1)\r\n\r\n{}".utf8)
        XCTAssertTrue(BridgeHTTPRequest.isCompleteHTTPRequest(oversizedRaw))
        XCTAssertNil(BridgeHTTPRequest.parse(oversizedRaw))

        // BridgeProtocol.isAuthorized
        XCTAssertTrue(BridgeProtocol.isAuthorized(request: parsedPost, expectedToken: created.token))
        let bearerReq = BridgeHTTPRequest(
            method: "POST",
            path: "/v1/event",
            headers: ["authorization": "Bearer \(created.token)"],
            body: Data()
        )
        XCTAssertTrue(BridgeProtocol.isAuthorized(request: bearerReq, expectedToken: created.token))
        let wrongReq = BridgeHTTPRequest(
            method: "POST",
            path: "/v1/event",
            headers: ["x-brownie-token": "wrong-token"],
            body: Data()
        )
        XCTAssertFalse(BridgeProtocol.isAuthorized(request: wrongReq, expectedToken: created.token))
        XCTAssertFalse(BridgeProtocol.isAuthorized(request: healthReq, expectedToken: created.token))
        XCTAssertFalse(BridgeProtocol.isAuthorized(request: parsedPost, expectedToken: ""))

        // BridgeProtocol.corsOrigin
        let extReq = BridgeHTTPRequest(method: "OPTIONS", path: "/v1/event", headers: ["origin": "chrome-extension://abc"], body: Data())
        XCTAssertEqual(BridgeProtocol.corsOrigin(for: extReq), "chrome-extension://abc")
        XCTAssertEqual(BridgeProtocol.corsOrigin(for: healthReq), "https://antigravity.google.com")
        let localReq = BridgeHTTPRequest(method: "GET", path: "/v1/health", headers: ["origin": "http://127.0.0.1:47821"], body: Data())
        XCTAssertEqual(BridgeProtocol.corsOrigin(for: localReq), "http://127.0.0.1:47821")
        let localhostReq = BridgeHTTPRequest(method: "GET", path: "/v1/health", headers: ["origin": "http://localhost:3000"], body: Data())
        XCTAssertEqual(BridgeProtocol.corsOrigin(for: localhostReq), "http://localhost:3000")

        let evilReq = BridgeHTTPRequest(method: "POST", path: "/v1/event", headers: ["origin": "https://evil.example.com"], body: Data())
        XCTAssertNil(BridgeProtocol.corsOrigin(for: evilReq))
        let suffixAttackReq = BridgeHTTPRequest(method: "POST", path: "/v1/event", headers: ["origin": "https://antigravity.google.com.evil.com"], body: Data())
        XCTAssertNil(BridgeProtocol.corsOrigin(for: suffixAttackReq))
        let loopbackAttackReq = BridgeHTTPRequest(method: "POST", path: "/v1/event", headers: ["origin": "http://127.0.0.1.evil.com"], body: Data())
        XCTAssertNil(BridgeProtocol.corsOrigin(for: loopbackAttackReq))

        // BridgeProtocol.makeHTTPResponse
        let corsResp = BridgeProtocol.makeHTTPResponse(
            statusCode: 200,
            statusText: "OK",
            jsonObject: ["ok": true],
            corsOrigin: "chrome-extension://abc"
        )
        let corsRespText = try XCTUnwrap(String(data: corsResp, encoding: .utf8))
        XCTAssertTrue(corsRespText.hasPrefix("HTTP/1.1 200 OK\r\n"))
        XCTAssertTrue(corsRespText.contains("Content-Type: application/json; charset=utf-8\r\n"))
        XCTAssertTrue(corsRespText.contains("Connection: close\r\n"))
        XCTAssertTrue(corsRespText.contains("Access-Control-Allow-Origin: chrome-extension://abc\r\n"))
        XCTAssertTrue(corsRespText.contains("Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n"))
        XCTAssertTrue(corsRespText.contains("Access-Control-Allow-Headers: Content-Type, X-Brownie-Token, Authorization\r\n"))
        XCTAssertTrue(corsRespText.contains("Vary: Origin\r\n"))
        XCTAssertTrue(corsRespText.hasSuffix("\r\n\r\n{\"ok\":true}"))

        let noCorsResp = BridgeProtocol.makeHTTPResponse(statusCode: 401, statusText: "Unauthorized", jsonObject: nil, corsOrigin: nil)
        let noCorsText = try XCTUnwrap(String(data: noCorsResp, encoding: .utf8))
        XCTAssertFalse(noCorsText.contains("Access-Control-Allow-Origin"))
        XCTAssertTrue(noCorsText.contains("Content-Length: 0\r\n"))

        // BridgeEventPayload & BridgeSnapshotPayload -> [HookEvent]
        let now = Date(timeIntervalSince1970: 1_700_000_200)
        let singlePayload = BridgeEventPayload(
            source: "codex",
            sessionId: "remote-cx-1",
            title: "  Remote Fix  ",
            status: "WAITING",
            pendingCommand: "swift test",
            summary: "Approval needed",
            cwd: "/remote/repo",
            deepLinkURL: "https://antigravity.google.com/r/abc?p=c%2Fremote-cx-1"
        )
        let singleEvent = try XCTUnwrap(singlePayload.toHookEvent(defaultSource: .antigravity, defaultClientApp: "Chrome", now: now))
        XCTAssertEqual(singleEvent.source, .codex)
        XCTAssertEqual(singleEvent.eventName, "Bridge.waiting")
        XCTAssertEqual(singleEvent.sessionId, "remote-cx-1")
        XCTAssertEqual(singleEvent.promptText, "Remote Fix")
        XCTAssertTrue(singleEvent.shouldUpdateTitle)
        XCTAssertEqual(singleEvent.status, .waiting)
        XCTAssertEqual(singleEvent.pendingCommand, "swift test")
        XCTAssertEqual(singleEvent.summary, "Approval needed")
        XCTAssertEqual(singleEvent.cwd, "/remote/repo")
        XCTAssertEqual(singleEvent.clientApp, "Chrome")
        XCTAssertEqual(singleEvent.deepLinkURL, "https://antigravity.google.com/r/abc?p=c%2Fremote-cx-1")
        XCTAssertTrue(singleEvent.isRemote)
        XCTAssertEqual(singleEvent.timestamp, now)

        let snapshot = BridgeSnapshotPayload(
            source: "antigravity",
            clientApp: "Chrome Extension",
            sessions: [
                BridgeEventPayload(
                    sessionId: "ag-r1",
                    title: "Deploy check",
                    status: "Running",
                    deepLinkURL: "https://antigravity.google.com/r/xyz"
                ),
                BridgeEventPayload(
                    sessionId: "ag-r2",
                    title: "   ",
                    status: "done",
                    isRemote: false
                ),
                BridgeEventPayload(
                    sessionId: "ag-invalid",
                    status: "unknown_status"
                )
            ]
        )
        let snapshotEvents = snapshot.toHookEvents(now: now)
        XCTAssertEqual(snapshotEvents.count, 2)
        XCTAssertEqual(snapshotEvents[0].source, .antigravity)
        XCTAssertEqual(snapshotEvents[0].eventName, "Bridge.running")
        XCTAssertEqual(snapshotEvents[0].clientApp, "Chrome Extension")
        XCTAssertEqual(snapshotEvents[0].deepLinkURL, "https://antigravity.google.com/r/xyz")
        XCTAssertTrue(snapshotEvents[0].isRemote)
        XCTAssertTrue(snapshotEvents[0].shouldUpdateTitle)
        XCTAssertEqual(snapshotEvents[1].status, .done)
        XCTAssertFalse(snapshotEvents[1].isRemote)
        XCTAssertFalse(snapshotEvents[1].shouldUpdateTitle)

        // HookNormalizer extracts boolean isRemote / is_remote safely
        let remoteHookData = Data("""
        {"conversationId":"ag-remote","lastUserInput":"hi","is_remote":true}
        """.utf8)
        let remoteHookEvent = HookNormalizer.normalize(source: .antigravity, eventName: "PreInvocation", stdinData: remoteHookData, now: now)
        XCTAssertEqual(remoteHookEvent?.isRemote, true)

        let numericIsRemoteData = Data("""
        {"session_id":"cx-num","last_assistant_message":"done","isRemote":1}
        """.utf8)
        let numericHookEvent = HookNormalizer.normalize(source: .codex, eventName: "Stop", stdinData: numericIsRemoteData, now: now)
        XCTAssertEqual(numericHookEvent?.isRemote, false)

        // Legacy HookEvent / SessionRecord / AppSettings JSON backward compatibility
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let legacyEventJSON = Data("""
        {
          "source": "antigravity",
          "eventName": "Stop",
          "sessionId": "legacy-r1",
          "status": "done",
          "timestamp": 1700000000,
          "shouldUpdateTitle": false
        }
        """.utf8)
        let decodedEvent = try decoder.decode(HookEvent.self, from: legacyEventJSON)
        XCTAssertFalse(decodedEvent.isRemote)

        let legacySessionJSON = Data("""
        {
          "id": "legacy-rs1",
          "source": "codex",
          "title": "Legacy",
          "isTitleCustom": false,
          "status": "done",
          "startedAt": 1700000000,
          "lastEventAt": 1700000005,
          "diffFiles": [],
          "totalAdded": 0,
          "totalDeleted": 0,
          "isArchived": false
        }
        """.utf8)
        let decodedSession = try decoder.decode(SessionRecord.self, from: legacySessionJSON)
        XCTAssertFalse(decodedSession.isRemote)

        let defaultSettings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        XCTAssertTrue(defaultSettings.remoteBridgeEnabled)
        XCTAssertEqual(defaultSettings.remoteBridgePort, 47821)
        XCTAssertTrue(defaultSettings.antigravityDesktopSyncEnabled)
    }

    // MARK: - DesktopSidebarParser & Desktop Sync Settings

    func testAppSettingsDesktopSyncBackwardCompatibility() throws {
        let legacyJSON = Data("""
        {"codexEnabled":true,"antigravityEnabled":true,"remoteBridgePort":47821}
        """.utf8)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: legacyJSON)
        XCTAssertTrue(decoded.antigravityDesktopSyncEnabled)

        let disabledJSON = Data("""
        {"antigravityDesktopSyncEnabled":false}
        """.utf8)
        let decodedDisabled = try JSONDecoder().decode(AppSettings.self, from: disabledJSON)
        XCTAssertFalse(decodedDisabled.antigravityDesktopSyncEnabled)
    }

    func testDesktopSidebarParserSectionsAndSpinner() {
        let windowFrame = AXRect(x: 0, y: 0, width: 1200, height: 800)
        let nodes: [AXNodeSnapshot] = [
            AXNodeSnapshot(index: 0, parentIndex: nil, depth: 0, role: "AXWindow", frame: windowFrame),
            // Needs you (English)
            AXNodeSnapshot(index: 1, parentIndex: 0, depth: 1, role: "AXHeading", value: "Needs you (1)", frame: AXRect(x: 16, y: 80, width: 220, height: 22)),
            AXNodeSnapshot(index: 2, parentIndex: 0, depth: 1, role: "AXButton", title: "Deploy staging cluster", frame: AXRect(x: 12, y: 110, width: 240, height: 36), isPressActionable: true),
            // Working (English)
            AXNodeSnapshot(index: 3, parentIndex: 0, depth: 1, role: "AXHeading", value: "Working", frame: AXRect(x: 16, y: 160, width: 220, height: 22)),
            AXNodeSnapshot(index: 4, parentIndex: 0, depth: 1, role: "AXRow", frame: AXRect(x: 12, y: 190, width: 240, height: 38), isPressActionable: true),
            AXNodeSnapshot(index: 5, parentIndex: 4, depth: 2, role: "AXStaticText", value: "Refactor auth middleware", frame: AXRect(x: 24, y: 196, width: 180, height: 18)),
            // Unread (Chinese)
            AXNodeSnapshot(index: 6, parentIndex: 0, depth: 1, role: "AXHeading", value: "未读 1", frame: AXRect(x: 16, y: 240, width: 220, height: 22)),
            AXNodeSnapshot(index: 7, parentIndex: 0, depth: 1, role: "AXLink", title: "整理发版说明", url: "https://antigravity.google.com/c/11111111-2222-3333-4444-555555555555", frame: AXRect(x: 12, y: 270, width: 240, height: 36), isPressActionable: true),
            // Recent with spinner child
            AXNodeSnapshot(index: 8, parentIndex: 0, depth: 1, role: "AXHeading", value: "最近", frame: AXRect(x: 16, y: 320, width: 220, height: 22)),
            AXNodeSnapshot(index: 9, parentIndex: 0, depth: 1, role: "AXButton", frame: AXRect(x: 12, y: 350, width: 240, height: 38), isPressActionable: true),
            AXNodeSnapshot(index: 10, parentIndex: 9, depth: 2, role: "AXStaticText", value: "Run nightly benchmark", frame: AXRect(x: 24, y: 358, width: 170, height: 18)),
            AXNodeSnapshot(index: 11, parentIndex: 9, depth: 2, role: "AXBusyIndicator", frame: AXRect(x: 220, y: 360, width: 14, height: 14), isBusy: true),
            // Chinese waiting & running sections
            AXNodeSnapshot(index: 12, parentIndex: 0, depth: 1, role: "AXHeading", value: "等待审批", frame: AXRect(x: 16, y: 400, width: 220, height: 22)),
            AXNodeSnapshot(index: 13, parentIndex: 0, depth: 1, role: "AXButton", title: "数据库迁移检查", frame: AXRect(x: 12, y: 430, width: 240, height: 36), isPressActionable: true),
            AXNodeSnapshot(index: 14, parentIndex: 0, depth: 1, role: "AXHeading", value: "运行中", frame: AXRect(x: 16, y: 480, width: 220, height: 22)),
            AXNodeSnapshot(index: 15, parentIndex: 0, depth: 1, role: "AXButton", title: "构建发布包", frame: AXRect(x: 12, y: 510, width: 240, height: 36), isPressActionable: true)
        ]

        let result = DesktopSidebarParser.parse(windowFrame: windowFrame, windowTitle: "Antigravity", nodes: nodes)
        XCTAssertEqual(result.conversations.count, 6)

        let byTitle = Dictionary(uniqueKeysWithValues: result.conversations.map { ($0.title, $0) })
        XCTAssertEqual(byTitle["Deploy staging cluster"]?.status, .waiting)
        XCTAssertEqual(byTitle["Deploy staging cluster"]?.shouldSurface, true)
        XCTAssertEqual(byTitle["Refactor auth middleware"]?.status, .running)
        XCTAssertEqual(byTitle["整理发版说明"]?.status, .done)
        XCTAssertEqual(byTitle["整理发版说明"]?.isUnread, true)
        XCTAssertEqual(byTitle["整理发版说明"]?.shouldSurface, true)
        XCTAssertEqual(byTitle["整理发版说明"]?.sessionId, "11111111-2222-3333-4444-555555555555")
        XCTAssertEqual(byTitle["Run nightly benchmark"]?.status, .running)
        XCTAssertEqual(byTitle["数据库迁移检查"]?.status, .waiting)
        XCTAssertEqual(byTitle["构建发布包"]?.status, .running)
    }

    func testDesktopSidebarParserTitleFalsePositiveGuardAndChromeFiltering() {
        let windowFrame = AXRect(x: 0, y: 0, width: 1200, height: 800)
        let nodes: [AXNodeSnapshot] = [
            AXNodeSnapshot(index: 0, parentIndex: nil, depth: 0, role: "AXWindow", frame: windowFrame),
            // Static nav/chrome items that must be filtered out
            AXNodeSnapshot(index: 1, parentIndex: 0, depth: 1, role: "AXButton", title: "New Conversation", frame: AXRect(x: 12, y: 40, width: 200, height: 32)),
            AXNodeSnapshot(index: 2, parentIndex: 0, depth: 1, role: "AXButton", title: "Projects", frame: AXRect(x: 12, y: 80, width: 200, height: 32)),
            AXNodeSnapshot(index: 3, parentIndex: 0, depth: 1, role: "AXButton", title: "Plugins", frame: AXRect(x: 12, y: 120, width: 200, height: 32)),
            AXNodeSnapshot(index: 4, parentIndex: 0, depth: 1, role: "AXButton", title: "Settings", frame: AXRect(x: 12, y: 160, width: 200, height: 32)),
            AXNodeSnapshot(index: 5, parentIndex: 0, depth: 1, role: "AXButton", title: "Remote", frame: AXRect(x: 12, y: 200, width: 200, height: 32)),
            AXNodeSnapshot(index: 6, parentIndex: 0, depth: 1, role: "AXButton", title: "新对话", frame: AXRect(x: 12, y: 240, width: 200, height: 32)),
            AXNodeSnapshot(index: 7, parentIndex: 0, depth: 1, role: "AXButton", title: "设置", frame: AXRect(x: 12, y: 280, width: 200, height: 32)),
            // Recent section with risky titles that contain "error" and "approve"
            AXNodeSnapshot(index: 8, parentIndex: 0, depth: 1, role: "AXHeading", value: "Recent", frame: AXRect(x: 16, y: 320, width: 200, height: 22)),
            AXNodeSnapshot(index: 9, parentIndex: 0, depth: 1, role: "AXButton", title: "Fix login error", frame: AXRect(x: 12, y: 350, width: 240, height: 36)),
            AXNodeSnapshot(index: 10, parentIndex: 0, depth: 1, role: "AXButton", title: "Approve PR workflow", frame: AXRect(x: 12, y: 392, width: 240, height: 36))
        ]

        let result = DesktopSidebarParser.parse(windowFrame: windowFrame, windowTitle: "Google Antigravity", nodes: nodes)
        XCTAssertEqual(result.conversations.count, 2)
        for conv in result.conversations {
            XCTAssertEqual(conv.status, .done)
            XCTAssertFalse(conv.isUnread)
            XCTAssertFalse(conv.shouldSurface)
        }
    }

    func testDesktopSidebarParserActiveMainPaneEnrichment() {
        let windowFrame = AXRect(x: 0, y: 0, width: 1200, height: 800)

        // 1. Selected sidebar conversation upgraded to waiting with pendingCommand
        let waitingNodes: [AXNodeSnapshot] = [
            AXNodeSnapshot(index: 0, parentIndex: nil, depth: 0, role: "AXWindow", frame: windowFrame),
            AXNodeSnapshot(index: 1, parentIndex: 0, depth: 1, role: "AXHeading", value: "Recent", frame: AXRect(x: 16, y: 60, width: 200, height: 20)),
            AXNodeSnapshot(index: 2, parentIndex: 0, depth: 1, role: "AXButton", title: "Migrate database schema", frame: AXRect(x: 12, y: 90, width: 240, height: 36), isSelected: true, isPressActionable: true),
            // Main pane approval dialog
            AXNodeSnapshot(index: 3, parentIndex: 0, depth: 1, role: "AXGroup", frame: AXRect(x: 420, y: 300, width: 520, height: 180)),
            AXNodeSnapshot(index: 4, parentIndex: 3, depth: 2, role: "AXStaticText", value: "Run DROP TABLE temp_logs?", frame: AXRect(x: 440, y: 320, width: 420, height: 24)),
            AXNodeSnapshot(index: 5, parentIndex: 3, depth: 2, role: "AXButton", title: "Allow once", frame: AXRect(x: 440, y: 360, width: 120, height: 32)),
            AXNodeSnapshot(index: 6, parentIndex: 3, depth: 2, role: "AXButton", title: "Deny", frame: AXRect(x: 580, y: 360, width: 90, height: 32))
        ]
        let waitingResult = DesktopSidebarParser.parse(windowFrame: windowFrame, windowTitle: "Antigravity", nodes: waitingNodes)
        XCTAssertEqual(waitingResult.activePaneStatus, .waiting)
        XCTAssertEqual(waitingResult.activePanePendingCommand, "Run DROP TABLE temp_logs?")
        XCTAssertEqual(waitingResult.conversations.count, 1)
        XCTAssertEqual(waitingResult.conversations[0].title, "Migrate database schema")
        XCTAssertEqual(waitingResult.conversations[0].status, .waiting)
        XCTAssertEqual(waitingResult.conversations[0].pendingCommand, "Run DROP TABLE temp_logs?")

        // 2. Collapsed sidebar with Stop button synthesizes running conversation from main heading
        let collapsedRunningNodes: [AXNodeSnapshot] = [
            AXNodeSnapshot(index: 0, parentIndex: nil, depth: 0, role: "AXWindow", frame: windowFrame),
            AXNodeSnapshot(index: 1, parentIndex: 0, depth: 1, role: "AXHeading", title: "Build release bundle", frame: AXRect(x: 440, y: 60, width: 320, height: 28)),
            AXNodeSnapshot(index: 2, parentIndex: 0, depth: 1, role: "AXButton", title: "Stop generating", frame: AXRect(x: 780, y: 700, width: 140, height: 32))
        ]
        let runningResult = DesktopSidebarParser.parse(windowFrame: windowFrame, windowTitle: "Antigravity", nodes: collapsedRunningNodes)
        XCTAssertEqual(runningResult.activePaneStatus, .running)
        XCTAssertEqual(runningResult.conversations.count, 1)
        XCTAssertEqual(runningResult.conversations[0].title, "Build release bundle")
        XCTAssertEqual(runningResult.conversations[0].status, .running)
        XCTAssertEqual(runningResult.conversations[0].nodeIndex, -1)
    }

    func testDesktopSidebarParserStableSessionIdDeterminism() {
        XCTAssertEqual(
            DesktopSidebarParser.stableSessionId(
                url: "https://antigravity.google.com/conversations/ABCDEF12-3456-7890-ABCD-EF1234567890",
                title: "Ignored title"
            ),
            "abcdef12-3456-7890-abcd-ef1234567890"
        )
        XCTAssertEqual(
            DesktopSidebarParser.stableSessionId(
                url: "https://antigravity.google.com/c/conv_alpha-42",
                title: "Ignored title"
            ),
            "conv_alpha-42"
        )
        XCTAssertEqual(
            DesktopSidebarParser.stableSessionId(
                url: "conversation://my-thread-99",
                title: "Ignored title"
            ),
            "my-thread-99"
        )

        let id1 = DesktopSidebarParser.stableSessionId(url: nil, title: "Fix Cache Miss… - Google Antigravity")
        let id2 = DesktopSidebarParser.stableSessionId(url: nil, title: "  fix  cache miss  ")
        let id3 = DesktopSidebarParser.stableSessionId(url: "https://antigravity.google.com/settings", title: "Fix Cache Miss")
        XCTAssertTrue(id1.hasPrefix("ag-desk-"))
        XCTAssertEqual(id1, id2)
        XCTAssertEqual(id1, id3)
    }

    // MARK: - UpdateManifest & UpdateComparator

    func testUpdateManifestDecodingAndDisplayLabel() throws {
        let json = Data("""
        {
          "version": "0.1.24",
          "build": 24,
          "commit": "abc1234",
          "notes": "feat: add in-app updater",
          "downloadURL": "https://github.com/ShuyaCui/Brownie/releases/download/v0.1.24/Brownie-macos-universal.zip",
          "sha256": "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
          "publishedAt": "2026-12-25T09:00:00Z"
        }
        """.utf8)
        let manifest = try JSONDecoder().decode(UpdateManifest.self, from: json)
        XCTAssertEqual(manifest.version, "0.1.24")
        XCTAssertEqual(manifest.build, 24)
        XCTAssertEqual(manifest.commit, "abc1234")
        XCTAssertEqual(manifest.publishedAt, "2026-12-25T09:00:00Z")

        XCTAssertEqual(AppVersionInfo(version: "0.1.24", build: 24, commit: "abc1234").displayLabel, "v0.1.24 (abc1234)")
        XCTAssertEqual(AppVersionInfo(version: "0.1.24", build: 24, commit: "").displayLabel, "v0.1.24")
    }

    func testUpdateComparatorVersionOrdering() {
        let validSHA = String(repeating: "a", count: 64)
        let validURL = "https://github.com/ShuyaCui/Brownie/releases/download/v0.1.24/Brownie-macos-universal.zip"

        let manifest24 = UpdateManifest(
            version: "0.1.24",
            build: 24,
            commit: "abc1234",
            notes: "update",
            downloadURL: validURL,
            sha256: validSHA
        )
        // Legacy build 1 upgrades to build 24
        XCTAssertTrue(UpdateComparator.isNewer(manifest: manifest24, current: AppVersionInfo(version: "0.1.0", build: 1)))
        // Equal build and version -> not newer
        XCTAssertFalse(UpdateComparator.isNewer(manifest: manifest24, current: AppVersionInfo(version: "0.1.24", build: 24)))
        // Higher build -> newer even if version looks smaller
        XCTAssertTrue(UpdateComparator.isNewer(manifest: manifest24, current: AppVersionInfo(version: "0.2.0", build: 23)))
        // Lower build -> not newer
        XCTAssertFalse(UpdateComparator.isNewer(manifest: manifest24, current: AppVersionInfo(version: "0.1.24", build: 25)))
        // Same build, higher numeric semver (0.1.24 > 0.1.9) -> newer
        XCTAssertTrue(UpdateComparator.isNewer(manifest: manifest24, current: AppVersionInfo(version: "0.1.9", build: 24)))
        XCTAssertEqual(UpdateComparator.compareVersionStrings("0.1.24", "0.1.9"), 1)
        XCTAssertEqual(UpdateComparator.compareVersionStrings("v0.1.9", "0.1.24"), -1)
        XCTAssertEqual(UpdateComparator.compareVersionStrings("0.1.24", "0.1.24"), 0)
    }

    func testUpdateComparatorSecurityValidation() {
        let validSHA = "0123456789abcdef0123456789ABCDEF0123456789abcdef0123456789abcdef"
        let current = AppVersionInfo(version: "0.1.0", build: 1)

        // Allowed URLs
        XCTAssertTrue(UpdateComparator.isAllowedDownloadURL("https://github.com/ShuyaCui/Brownie/releases/download/v0.1.24/Brownie-macos-universal.zip"))
        XCTAssertTrue(UpdateComparator.isAllowedDownloadURL("https://objects.githubusercontent.com/github-production-release-asset/123/456"))
        XCTAssertTrue(UpdateComparator.isAllowedDownloadURL("https://release-assets.githubusercontent.com/github-production-release-asset/123/456"))

        // Rejected URLs
        XCTAssertFalse(UpdateComparator.isAllowedDownloadURL("http://github.com/ShuyaCui/Brownie/releases/download/v0.1.24/Brownie.zip"))
        XCTAssertFalse(UpdateComparator.isAllowedDownloadURL("https://evil.example.com/ShuyaCui/Brownie/releases/download/v0.1.24/Brownie.zip"))
        XCTAssertFalse(UpdateComparator.isAllowedDownloadURL("https://github.com/other/Brownie/releases/download/v0.1.24/Brownie.zip"))
        XCTAssertFalse(UpdateComparator.isAllowedDownloadURL("https://github.com/ShuyaCui/Brownie/blob/main/Brownie.zip"))

        let badURLManifest = UpdateManifest(
            version: "0.1.24",
            build: 24,
            commit: "abc1234",
            notes: "bad",
            downloadURL: "http://github.com/ShuyaCui/Brownie/releases/download/v0.1.24/Brownie.zip",
            sha256: validSHA
        )
        XCTAssertFalse(UpdateComparator.isNewer(manifest: badURLManifest, current: current))

        let badSHAManifest = UpdateManifest(
            version: "0.1.24",
            build: 24,
            commit: "abc1234",
            notes: "bad sha",
            downloadURL: "https://github.com/ShuyaCui/Brownie/releases/download/v0.1.24/Brownie-macos-universal.zip",
            sha256: "short-sha"
        )
        XCTAssertFalse(UpdateComparator.isNewer(manifest: badSHAManifest, current: current))

        let nonHexManifest = UpdateManifest(
            version: "0.1.24",
            build: 24,
            commit: "abc1234",
            notes: "non hex",
            downloadURL: "https://github.com/ShuyaCui/Brownie/releases/download/v0.1.24/Brownie-macos-universal.zip",
            sha256: String(repeating: "z", count: 64)
        )
        XCTAssertFalse(UpdateComparator.isNewer(manifest: nonHexManifest, current: current))

        let validManifest = UpdateManifest(
            version: "0.1.24",
            build: 24,
            commit: "abc1234",
            notes: "ok",
            downloadURL: "https://objects.githubusercontent.com/assets/Brownie-macos-universal.zip",
            sha256: validSHA
        )
        XCTAssertTrue(UpdateComparator.isNewer(manifest: validManifest, current: current))
    }

    // MARK: - Conversation Title Resolution

    func testPbtxtTitleParserChineseOctalAndEscapes() {
        let singleLine = #"title:"Port tds to python" last_user_view_time:{seconds:1788023041 nanos:249000000}"#
        XCTAssertEqual(ConversationTitleResolver.parsePbtxtTitle(from: singleLine), "Port tds to python")

        let octalChinese = #"title: "\344\277\256\345\244\215\347\231\273\345\275\225\351\241\265""#
        XCTAssertEqual(ConversationTitleResolver.parsePbtxtTitle(from: octalChinese), "修复登录页")

        let mixedConcat = #"title: "Hello \"Brownie\" " "\344\270\226\347\225\214""#
        XCTAssertEqual(ConversationTitleResolver.parsePbtxtTitle(from: mixedConcat), #"Hello "Brownie" 世界"#)

        let nonMatching = """
        subtitle: "Nope"
        other_title: "Nope"
        nested {
          title: "Nested Nope"
        }
        metadata: "title: \\"Fake\\""
        """
        XCTAssertNil(ConversationTitleResolver.parsePbtxtTitle(from: nonMatching))

        let placeholder = #"title: "Untitled Conversation""#
        XCTAssertNil(ConversationTitleResolver.parsePbtxtTitle(from: placeholder))
    }

    func testCodexSessionIndexLatestWinsAndRolloutFallback() throws {
        let indexContent = """
        {"id":"thread-1","thread_name":"Initial auto name","updated_at":"2026-12-25T00:00:00Z"}
        {"id":"thread-2","thread_name":"Other thread","updated_at":"2026-12-25T00:01:00Z"}
        {"id":"thread-1","thread_name":"修复 LLM 筛选评分脚本","updated_at":"2026-12-25T00:05:00Z"}
        """
        let parsed = ConversationTitleResolver.parseCodexSessionIndex(data: Data(indexContent.utf8))
        XCTAssertEqual(parsed["thread-1"], "修复 LLM 筛选评分脚本")
        XCTAssertEqual(parsed["thread-2"], "Other thread")

        let temp = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }

        let rolloutFallbackURL = temp.appendingPathComponent("rollout-fallback.jsonl")
        let fallbackLines = [
            #"{"type":"session_meta","payload":{"id":"cx-fall","cwd":"/Users/suya/Projects/app"}}"#,
            #"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"<environment_context>ctx</environment_context>"}]}}"#,
            ##"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"# AGENTS.md instructions for repo"}]}}"##,
            #"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"Refactor token refresh logic"}]}}"#
        ].joined(separator: "\n")
        try Data(fallbackLines.utf8).write(to: rolloutFallbackURL)

        XCTAssertEqual(
            ConversationTitleResolver.parseCodexRolloutTitle(from: rolloutFallbackURL),
            ResolvedConversationTitle(title: "Refactor token refresh logic", source: .prompt)
        )

        let rolloutMetaURL = temp.appendingPathComponent("rollout-meta.jsonl")
        let metaLines = [
            #"{"type":"session_meta","payload":{"id":"cx-meta","thread_name":"Real Thread Title"}}"#,
            #"{"type":"event_msg","payload":{"type":"user_message","message":"Ignored prompt"}}"#
        ].joined(separator: "\n")
        try Data(metaLines.utf8).write(to: rolloutMetaURL)

        XCTAssertEqual(
            ConversationTitleResolver.parseCodexRolloutTitle(from: rolloutMetaURL),
            ResolvedConversationTitle(title: "Real Thread Title", source: .canonical)
        )

        let customCodexHome = temp.appendingPathComponent("custom-codex", isDirectory: true)
        let customTranscript = customCodexHome
            .appendingPathComponent("sessions/2026/12/25/rollout-abc.jsonl").path
        let homes = ConversationTitleResolver.resolveCodexHomes(
            transcriptPath: customTranscript,
            environment: [:],
            homeDirectory: temp
        )
        XCTAssertEqual(homes.first?.standardizedFileURL.path, customCodexHome.standardizedFileURL.path)
        XCTAssertTrue(homes.contains(where: { $0.standardizedFileURL.path == temp.appendingPathComponent(".codex").standardizedFileURL.path }))
    }

    func testAntigravitySubagentFilteringAndTranscriptTitle() throws {
        let subagentPayload = Data("""
        {
          "conversationId": "sub-123",
          "rootConversationId": "root-456",
          "hookEventName": "Stop",
          "terminationReason": "NO_TOOL_CALL",
          "fullyIdle": true
        }
        """.utf8)
        XCTAssertNil(HookNormalizer.normalize(source: .antigravity, eventName: "Stop", stdinData: subagentPayload))

        let subagentAskPayload = Data("""
        {
          "conversationId": "sub-123",
          "rootConversationId": "root-456",
          "hookEventName": "PreToolUse",
          "toolCall": {
            "name": "ask_question",
            "args": { "question": "Proceed with deployment?" }
          }
        }
        """.utf8)
        let subagentAskEvent = try XCTUnwrap(HookNormalizer.normalize(source: .antigravity, eventName: "PreToolUse", stdinData: subagentAskPayload))
        XCTAssertEqual(subagentAskEvent.sessionId, "root-456")
        XCTAssertEqual(subagentAskEvent.status, .waiting)
        XCTAssertEqual(subagentAskEvent.pendingCommand, "Proceed with deployment?")

        let rootPayload = Data("""
        {
          "conversationId": "root-456",
          "rootConversationId": "root-456",
          "hookEventName": "PreInvocation",
          "invocationNum": 0,
          "lastUserInput": "2+3",
          "transcriptPath": "/Users/dev/.gemini/antigravity/brain/root-456/.system_generated/logs/transcript.jsonl",
          "conversationTitle": "算术调试对话"
        }
        """.utf8)
        let rootEvent = try XCTUnwrap(HookNormalizer.normalize(source: .antigravity, eventName: "PreInvocation", stdinData: rootPayload))
        XCTAssertEqual(rootEvent.sessionId, "root-456")
        XCTAssertEqual(rootEvent.transcriptPath, "/Users/dev/.gemini/antigravity/brain/root-456/.system_generated/logs/transcript.jsonl")
        XCTAssertEqual(rootEvent.conversationTitle, "算术调试对话")

        let noRootPayload = Data("""
        {
          "conversationId": "solo-789",
          "hookEventName": "PreInvocation",
          "invocationNum": 0,
          "lastUserInput": "检查 CI 配置"
        }
        """.utf8)
        let soloEvent = try XCTUnwrap(HookNormalizer.normalize(source: .antigravity, eventName: "PreInvocation", stdinData: noRootPayload))
        XCTAssertEqual(soloEvent.sessionId, "solo-789")

        let temp = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }
        let transcriptURL = temp.appendingPathComponent("transcript.jsonl")
        let transcript = [
            #"{"step_index":0,"type":"SYSTEM_MESSAGE","source":"system","content":"boot"}"#,
            #"{"step_index":1,"type":"USER_INPUT","source":"user","content":"<environment_context>x</environment_context>\n<USER_REQUEST>\nFix SwiftUI floating window\n</USER_REQUEST>"}"#
        ].joined(separator: "\n")
        try Data(transcript.utf8).write(to: transcriptURL)

        XCTAssertEqual(
            ConversationTitleResolver.parseAntigravityTranscriptTitle(from: transcriptURL),
            ResolvedConversationTitle(title: "Fix SwiftUI floating window", source: .prompt)
        )
    }

    func testSessionRecordTitleSourceBackwardCompatDecoding() throws {
        func decodeLegacy(title: String, isTitleCustom: Bool, cwd: String?) throws -> SessionRecord {
            var dict: [String: Any] = [
                "id": "legacy-1",
                "source": "codex",
                "title": title,
                "isTitleCustom": isTitleCustom,
                "status": "running",
                "startedAt": "2026-12-25T00:00:00Z",
                "lastEventAt": "2026-12-25T00:00:00Z",
                "diffFiles": [],
                "totalAdded": 0,
                "totalDeleted": 0,
                "isArchived": false
            ]
            if let cwd {
                dict["cwd"] = cwd
            }
            let data = try JSONSerialization.data(withJSONObject: dict)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(SessionRecord.self, from: data)
        }

        let custom = try decodeLegacy(title: "My Name", isTitleCustom: true, cwd: "/Users/suya/Projects/foo")
        XCTAssertEqual(custom.titleSource, .custom)
        XCTAssertNil(custom.transcriptPath)

        let truncatedFolder = try decodeLegacy(
            title: "llm-intelligence-sc…",
            isTitleCustom: false,
            cwd: "/Users/suya/Projects/llm-intelligence-screening"
        )
        XCTAssertEqual(truncatedFolder.titleSource, .fallback)

        let promptTitle = try decodeLegacy(title: "2+3", isTitleCustom: false, cwd: "/Users/suya/Projects/foo")
        XCTAssertEqual(promptTitle.titleSource, .prompt)

        let defaultFallback = try decodeLegacy(title: "新任务", isTitleCustom: false, cwd: nil)
        XCTAssertEqual(defaultFallback.titleSource, .fallback)
    }

    func testConversationTitleResolverEndToEndWithSQLite() async throws {
        let fm = FileManager.default
        let tempHome = try makeTempDirectory()
        defer { try? fm.removeItem(at: tempHome) }

        let codexDir = tempHome.appendingPathComponent(".codex", isDirectory: true)
        let agDir = tempHome.appendingPathComponent(".gemini/antigravity", isDirectory: true)
        let agAnnotations = agDir.appendingPathComponent("annotations", isDirectory: true)
        let agTranscriptLogs = agDir.appendingPathComponent("brain/ag-trans/.system_generated/logs", isDirectory: true)

        try fm.createDirectory(at: codexDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: agAnnotations, withIntermediateDirectories: true)
        try fm.createDirectory(at: agTranscriptLogs, withIntermediateDirectories: true)

        let indexURL = codexDir.appendingPathComponent("session_index.jsonl")
        let indexData = Data("""
        {"id":"cx-indexed","thread_name":"Old Index Name"}
        {"id":"cx-indexed","thread_name":"Renamed Index Title"}
        """.utf8)
        try indexData.write(to: indexURL)

        let pbtxtURL = agAnnotations.appendingPathComponent("ag-annotated.pbtxt")
        let pbtxtData = Data(#"title: "\344\274\230\345\214\226\346\240\207\351\242\230\345\220\214\346\255\245""#.utf8)
        try pbtxtData.write(to: pbtxtURL)

        let agTranscriptURL = agTranscriptLogs.appendingPathComponent("transcript.jsonl")
        let agTranscriptData = Data(#"{"step_index":0,"type":"USER_INPUT","source":"user","content":"<USER_REQUEST>Build menu bar widget</USER_REQUEST>"}"#.utf8)
        try agTranscriptData.write(to: agTranscriptURL)

        #if canImport(SQLite3)
        let codexDB = codexDir.appendingPathComponent("state_5.sqlite")
        try executeSQL(at: codexDB, statements: [
            "CREATE TABLE threads (id TEXT PRIMARY KEY, title TEXT, first_user_message TEXT);",
            "INSERT INTO threads (id, title, first_user_message) VALUES ('cx-indexed', 'Stale SQLite Title', 'first msg');",
            "INSERT INTO threads (id, title, first_user_message) VALUES ('cx-sqlite-canon', 'LLM Intelligence Screening Audit', 'Run initial screening');",
            "INSERT INTO threads (id, title, first_user_message) VALUES ('cx-sqlite-raw', 'Run initial screening prompt', 'Run initial screening prompt');"
        ])

        let agDB = agDir.appendingPathComponent("conversation_summaries.db")
        try executeSQL(at: agDB, statements: [
            "CREATE TABLE conversation_summaries (conversation_id TEXT PRIMARY KEY, title TEXT);",
            "INSERT INTO conversation_summaries (conversation_id, title) VALUES ('ag-annotated', 'Old DB Title');",
            "INSERT INTO conversation_summaries (conversation_id, title) VALUES ('ag-db-only', 'Remote Agent Task Name');"
        ])
        #endif

        let resolver = ConversationTitleResolver(homeDirectory: tempHome, environment: [:])

        // Codex session_index.jsonl wins over SQLite.
        let cxIndexed = await resolver.resolve(TitleLookupRequest(sessionId: "cx-indexed", source: .codex))
        XCTAssertEqual(cxIndexed, ResolvedConversationTitle(title: "Renamed Index Title", source: .canonical))

        // Antigravity annotations/*.pbtxt wins over SQLite.
        let agAnnotated = await resolver.resolve(TitleLookupRequest(sessionId: "ag-annotated", source: .antigravity))
        XCTAssertEqual(agAnnotated, ResolvedConversationTitle(title: "优化标题同步", source: .canonical))

        // Antigravity transcript fallback extracts first USER_REQUEST as .prompt.
        let agTranscript = await resolver.resolve(TitleLookupRequest(sessionId: "ag-trans", source: .antigravity))
        XCTAssertEqual(agTranscript, ResolvedConversationTitle(title: "Build menu bar widget", source: .prompt))

        #if canImport(SQLite3)
        let cxCanon = await resolver.resolve(TitleLookupRequest(sessionId: "cx-sqlite-canon", source: .codex))
        XCTAssertEqual(cxCanon, ResolvedConversationTitle(title: "LLM Intelligence Screening Audit", source: .canonical))

        let cxRaw = await resolver.resolve(TitleLookupRequest(sessionId: "cx-sqlite-raw", source: .codex))
        XCTAssertEqual(cxRaw, ResolvedConversationTitle(title: "Run initial screening prompt", source: .prompt))

        let agDBOnly = await resolver.resolve(TitleLookupRequest(sessionId: "ag-db-only", source: .antigravity))
        XCTAssertEqual(agDBOnly, ResolvedConversationTitle(title: "Remote Agent Task Name", source: .canonical))
        #endif
    }

    #if canImport(SQLite3)
    private func executeSQL(at dbURL: URL, statements: [String]) throws {
        var db: OpaquePointer?
        let rc = sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil)
        guard rc == SQLITE_OK, let opened = db else {
            if let db { sqlite3_close(db) }
            XCTFail("Failed to create temp sqlite db at \(dbURL.path): rc=\(rc)")
            return
        }
        defer { sqlite3_close(opened) }
        for sql in statements {
            var errMsg: UnsafeMutablePointer<CChar>?
            let execRC = sqlite3_exec(opened, sql, nil, nil, &errMsg)
            if execRC != SQLITE_OK {
                let message = errMsg.map { String(cString: $0) } ?? "unknown"
                sqlite3_free(errMsg)
                XCTFail("SQL failed (\(execRC)): \(sql) -> \(message)")
                return
            }
        }
    }
    #endif

    // MARK: - Antigravity Background Task Lifecycle

    func testAntigravityStopFullyIdleAndCancellation() {
        let bgWaitData = Data("""
        {
          "conversationId": "892b5083-49d6-436f-b866-3418ce20835f",
          "terminationReason": "NO_TOOL_CALL",
          "fullyIdle": false
        }
        """.utf8)
        let bgWait = HookNormalizer.normalize(source: .antigravity, eventName: "Stop", stdinData: bgWaitData)
        XCTAssertEqual(bgWait?.status, .running)

        let bgWaitSnake = Data("""
        {
          "conversationId": "892b5083-49d6-436f-b866-3418ce20835f",
          "fully_idle": false
        }
        """.utf8)
        let bgWaitSnakeEvent = HookNormalizer.normalize(source: .antigravity, eventName: "Stop", stdinData: bgWaitSnake)
        XCTAssertEqual(bgWaitSnakeEvent?.status, .running)

        let canceledData = Data("""
        {
          "conversationId": "892b5083-49d6-436f-b866-3418ce20835f",
          "terminationReason": "USER_CANCELED",
          "fullyIdle": false
        }
        """.utf8)
        let canceled = HookNormalizer.normalize(source: .antigravity, eventName: "Stop", stdinData: canceledData)
        XCTAssertEqual(canceled?.status, .done)

        let errorData = Data("""
        {
          "conversationId": "892b5083-49d6-436f-b866-3418ce20835f",
          "terminationReason": "ERROR",
          "fullyIdle": false,
          "error": "boom"
        }
        """.utf8)
        let errEvent = HookNormalizer.normalize(source: .antigravity, eventName: "Stop", stdinData: errorData)
        XCTAssertEqual(errEvent?.status, .error)
        XCTAssertEqual(errEvent?.summary, "boom")

        let trueIdleData = Data("""
        {
          "conversationId": "892b5083-49d6-436f-b866-3418ce20835f",
          "terminationReason": "NO_TOOL_CALL",
          "fullyIdle": true
        }
        """.utf8)
        let trueIdle = HookNormalizer.normalize(source: .antigravity, eventName: "Stop", stdinData: trueIdleData)
        XCTAssertEqual(trueIdle?.status, .done)

        let omittedIdleData = Data("""
        {
          "conversationId": "892b5083-49d6-436f-b866-3418ce20835f",
          "terminationReason": "NO_TOOL_CALL"
        }
        """.utf8)
        let omittedIdle = HookNormalizer.normalize(source: .antigravity, eventName: "Stop", stdinData: omittedIdleData)
        XCTAssertEqual(omittedIdle?.status, .done)
    }

    func testAntigravityTimestampAndWorkspaceParsing() {
        let ts1 = ConversationTitleResolver.parseAntigravityTimestamp("2026-12-28 08:37:18.560081+00:00")
        XCTAssertNotNil(ts1)
        let ts2 = ConversationTitleResolver.parseAntigravityTimestamp("2026-12-28 08:36:43.93018+00:00")
        XCTAssertNotNil(ts2)
        if let ts1, let ts2 {
            XCTAssertGreaterThan(ts1, ts2)
        }

        XCTAssertEqual(
            ConversationTitleResolver.parseAntigravityWorkspaceCwd(#"["file:///Users/suya/Projects/evaluation-platform"]"#),
            "/Users/suya/Projects/evaluation-platform"
        )
        XCTAssertNil(ConversationTitleResolver.parseAntigravityWorkspaceCwd("[]"))

        // Waiting must beat not_fully_idle and RUNNING.
        XCTAssertEqual(
            ConversationTitleResolver.classifyAntigravityStatus(
                statusText: "CASCADE_RUN_STATUS_WAITING_FOR_USER",
                notFullyIdle: true,
                killed: false
            ),
            .waiting
        )
        XCTAssertEqual(
            ConversationTitleResolver.classifyAntigravityStatus(
                statusText: "CASCADE_RUN_STATUS_IDLE",
                notFullyIdle: true,
                killed: false
            ),
            .running
        )
        XCTAssertEqual(
            ConversationTitleResolver.classifyAntigravityStatus(
                statusText: "CASCADE_RUN_STATUS_WAITING_FOR_USER",
                notFullyIdle: true,
                killed: true
            ),
            .idle
        )
    }

    func testDesktopSidebarParserChineseApprovalLabels() throws {
        let nodes = [
            AXNodeSnapshot(index: 0, parentIndex: nil, depth: 0, role: "AXWindow", frame: AXRect(x: 0, y: 0, width: 1200, height: 800)),
            AXNodeSnapshot(index: 1, parentIndex: 0, depth: 1, role: "AXGroup", frame: AXRect(x: 0, y: 0, width: 280, height: 800)),
            AXNodeSnapshot(index: 2, parentIndex: 1, depth: 2, role: "AXStaticText", title: "待审核", frame: AXRect(x: 12, y: 60, width: 120, height: 20)),
            AXNodeSnapshot(index: 3, parentIndex: 1, depth: 2, role: "AXButton", title: "部署检查脚本", frame: AXRect(x: 12, y: 92, width: 220, height: 34), isPressActionable: true),
            AXNodeSnapshot(index: 4, parentIndex: 0, depth: 1, role: "AXGroup", frame: AXRect(x: 280, y: 0, width: 920, height: 800)),
            AXNodeSnapshot(index: 5, parentIndex: 4, depth: 2, role: "AXButton", title: "授权", frame: AXRect(x: 420, y: 700, width: 80, height: 28), isPressActionable: true),
            AXNodeSnapshot(index: 6, parentIndex: 4, depth: 2, role: "AXButton", title: "拒绝", frame: AXRect(x: 520, y: 700, width: 80, height: 28), isPressActionable: true)
        ]
        let parsed = DesktopSidebarParser.parse(
            windowFrame: AXRect(x: 0, y: 0, width: 1200, height: 800),
            windowTitle: "Antigravity",
            nodes: nodes
        )
        let conv = try XCTUnwrap(parsed.conversations.first(where: { $0.title == "部署检查脚本" }))
        XCTAssertEqual(conv.status, .waiting)
        XCTAssertEqual(parsed.activePaneStatus, .waiting)
    }

    #if canImport(SQLite3)
    func testAntigravityRuntimeStateSQLiteQueries() async throws {
        let fm = FileManager.default
        let tempHome = try makeTempDirectory()
        defer { try? fm.removeItem(at: tempHome) }

        let agDir = tempHome.appendingPathComponent(".gemini/antigravity", isDirectory: true)
        try fm.createDirectory(at: agDir, withIntermediateDirectories: true)

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let now = Date()
        let nowText = iso.string(from: now).replacingOccurrences(of: "T", with: " ").replacingOccurrences(of: "Z", with: "+00:00")
        let oldText = iso.string(from: now.addingTimeInterval(-10_800)).replacingOccurrences(of: "T", with: " ").replacingOccurrences(of: "Z", with: "+00:00")

        let modernDB = agDir.appendingPathComponent("conversation_summaries.db")
        try executeSQL(at: modernDB, statements: [
            """
            CREATE TABLE conversation_summaries (
                conversation_id TEXT PRIMARY KEY,
                title TEXT,
                preview TEXT,
                last_modified_time TEXT,
                workspace_uris TEXT,
                status TEXT,
                parent_conversation_id TEXT,
                nesting_depth INTEGER,
                not_fully_idle INTEGER,
                killed INTEGER
            );
            """,
            "INSERT INTO conversation_summaries VALUES ('bg-cospan', 'Cospan Review', '', '\(nowText)', '[\"file:///Users/suya/Projects/eval\"]', 'CASCADE_RUN_STATUS_IDLE', '', 0, 1, 0);",
            "INSERT INTO conversation_summaries VALUES ('active-run', 'Active Run', '', '\(nowText)', '[]', 'CASCADE_RUN_STATUS_RUNNING', '', 0, 0, 0);",
            "INSERT INTO conversation_summaries VALUES ('truly-idle', 'Truly Idle', '', '\(nowText)', '[]', 'CASCADE_RUN_STATUS_IDLE', '', 0, 0, 0);",
            "INSERT INTO conversation_summaries VALUES ('killed-task', 'Killed Task', '', '\(nowText)', '[]', 'CASCADE_RUN_STATUS_RUNNING', '', 0, 1, 1);",
            "INSERT INTO conversation_summaries VALUES ('waiting-user', 'Waiting User', '', '\(nowText)', '[\"file:///Users/suya/Projects/app\"]', 'CASCADE_RUN_STATUS_WAITING_FOR_USER', '', 0, 0, 0);",
            "INSERT INTO conversation_summaries VALUES ('waiting-not-idle', 'Waiting Not Idle', '', '\(nowText)', '[]', 'CASCADE_RUN_STATUS_WAITING_FOR_USER', '', 0, 1, 0);",
            "INSERT INTO conversation_summaries VALUES ('stale-run', 'Stale Run', '', '\(oldText)', '[]', 'CASCADE_RUN_STATUS_RUNNING', '', 0, 0, 0);",
            "INSERT INTO conversation_summaries VALUES ('root-with-child-run', 'Muse Video', '', '\(oldText)', '[\"file:///Users/suya/Projects/eval\"]', 'CASCADE_RUN_STATUS_IDLE', '', 0, 0, 0);",
            "INSERT INTO conversation_summaries VALUES ('child-run', '', '', '\(nowText)', '[]', 'CASCADE_RUN_STATUS_RUNNING', 'root-with-child-run', 1, 0, 0);",
            "INSERT INTO conversation_summaries VALUES ('root-with-child-wait', 'Parent Wait', '', '\(nowText)', '[]', 'CASCADE_RUN_STATUS_IDLE', '', 0, 0, 0);",
            "INSERT INTO conversation_summaries VALUES ('child-wait', '', '', '\(nowText)', '[]', 'CASCADE_RUN_STATUS_WAITING_FOR_USER', 'root-with-child-wait', 1, 0, 0);",
            "INSERT INTO conversation_summaries VALUES ('root-with-killed-child', 'Parent Killed Child', '', '\(nowText)', '[]', 'CASCADE_RUN_STATUS_IDLE', '', 0, 0, 0);",
            "INSERT INTO conversation_summaries VALUES ('child-killed', '', '', '\(nowText)', '[]', 'CASCADE_RUN_STATUS_RUNNING', 'root-with-killed-child', 1, 0, 1);"
        ])

        XCTAssertEqual(ConversationTitleResolver.queryAntigravityRuntimeState(at: modernDB, conversationId: "bg-cospan"), .running)
        XCTAssertEqual(ConversationTitleResolver.queryAntigravityRuntimeState(at: modernDB, conversationId: "active-run"), .running)
        XCTAssertEqual(ConversationTitleResolver.queryAntigravityRuntimeState(at: modernDB, conversationId: "truly-idle"), .idle)
        XCTAssertEqual(ConversationTitleResolver.queryAntigravityRuntimeState(at: modernDB, conversationId: "killed-task"), .idle)
        XCTAssertEqual(ConversationTitleResolver.queryAntigravityRuntimeState(at: modernDB, conversationId: "waiting-user"), .waiting)
        XCTAssertEqual(ConversationTitleResolver.queryAntigravityRuntimeState(at: modernDB, conversationId: "waiting-not-idle"), .waiting)
        XCTAssertEqual(ConversationTitleResolver.queryAntigravityRuntimeState(at: modernDB, conversationId: "root-with-child-run"), .running)
        XCTAssertEqual(ConversationTitleResolver.queryAntigravityRuntimeState(at: modernDB, conversationId: "root-with-child-wait"), .waiting)
        XCTAssertEqual(ConversationTitleResolver.queryAntigravityRuntimeState(at: modernDB, conversationId: "root-with-killed-child"), .idle)

        let resolver = ConversationTitleResolver(homeDirectory: tempHome, environment: [:])
        let meta = await resolver.resolveMetadata(TitleLookupRequest(sessionId: "bg-cospan", source: .antigravity))
        XCTAssertEqual(meta.title, ResolvedConversationTitle(title: "Cospan Review", source: .canonical))
        XCTAssertEqual(meta.antigravityRuntimeState, .running)

        let discovered = await resolver.discoverActiveAntigravityThreads(now: now, trackedSessionIds: ["truly-idle"])
        let ids = Set(discovered.map(\.sessionId))
        XCTAssertEqual(ids, Set(["bg-cospan", "active-run", "truly-idle", "waiting-user", "waiting-not-idle", "root-with-child-run", "root-with-child-wait"]))
        XCTAssertFalse(ids.contains("child-run"))
        XCTAssertFalse(ids.contains("child-wait"))
        XCTAssertFalse(ids.contains("stale-run"))

        let parentRun = try XCTUnwrap(discovered.first(where: { $0.sessionId == "root-with-child-run" }))
        XCTAssertEqual(parentRun.runtimeState, .running)
        XCTAssertEqual(parentRun.cwd, "/Users/suya/Projects/eval")

        let parentWait = try XCTUnwrap(discovered.first(where: { $0.sessionId == "root-with-child-wait" }))
        XCTAssertEqual(parentWait.runtimeState, .waiting)

        let waitingUser = try XCTUnwrap(discovered.first(where: { $0.sessionId == "waiting-user" }))
        XCTAssertEqual(waitingUser.runtimeState, .waiting)
        XCTAssertEqual(waitingUser.cwd, "/Users/suya/Projects/app")

        // Legacy schema without status/not_fully_idle/killed returns nil runtimeState while still resolving title.
        let legacyDB = tempHome.appendingPathComponent("legacy_summaries.db")
        try executeSQL(at: legacyDB, statements: [
            "CREATE TABLE conversation_summaries (conversation_id TEXT PRIMARY KEY, title TEXT);",
            "INSERT INTO conversation_summaries VALUES ('legacy-id', 'Legacy Conversation');"
        ])
        XCTAssertNil(ConversationTitleResolver.queryAntigravityRuntimeState(at: legacyDB, conversationId: "legacy-id"))
        XCTAssertEqual(ConversationTitleResolver.queryAntigravitySummariesDatabase(at: legacyDB, conversationId: "legacy-id"), "Legacy Conversation")
    }
    #endif

    // MARK: - Codex Live Rollout Discovery & Subagent Filtering

    func testCodexRolloutStatusClassification() {
        let activeLines = [
            #"{"type":"response_item","payload":{"type":"custom_tool_call","name":"shell"}}"#,
            #"{"type":"token_usage_record","payload":{}}"#,
            #"{"type":"event_msg","payload":{"type":"raw_response_completed"}}"#,
            #"{"type":"response_item","payload":{"type":"custom_tool_call_output","output":"ok"}}"#,
            #"{"type":"event_msg","payload":{"type":"token_count"}}"#,
            #"{"type":"response_item","payload":{"type":"message","role":"assistant","content":[{"type":"text","text":"Working"}]}}"#,
            #"{"type":"world_state","payload":{}}"#,
            #"{"type":"event_msg","payload":{"type":"item_completed"}}"#
        ].joined(separator: "\n")
        let active = ConversationTitleResolver.parseCodexRolloutStatus(
            fromTailData: Data(activeLines.utf8),
            startsMidLine: false
        )
        XCTAssertEqual(active?.state, .running)
        XCTAssertNil(active?.pendingCommand)

        let completeLines = [
            #"{"type":"response_item","payload":{"type":"reasoning"}}"#,
            #"{"type":"event_msg","payload":{"type":"item_completed"}}"#,
            #"{"type":"response_item","payload":{"type":"message","role":"assistant","content":[{"type":"text","text":"Done"}]}}"#,
            #"{"type":"token_usage_record","payload":{}}"#,
            #"{"type":"event_msg","payload":{"type":"token_count"}}"#,
            #"{"type":"event_msg","payload":{"type":"task_complete"}}"#
        ].joined(separator: "\n")
        let completed = ConversationTitleResolver.parseCodexRolloutStatus(
            fromTailData: Data(completeLines.utf8),
            startsMidLine: false
        )
        XCTAssertEqual(completed?.state, .idle)

        let completeWithTrailingMeta = [
            #"{"type":"response_item","payload":{"type":"custom_tool_call_output","output":"ok"}}"#,
            #"{"type":"event_msg","payload":{"type":"task_complete"}}"#,
            #"{"type":"event_msg","payload":{"type":"thread_settings_applied"}}"#
        ].joined(separator: "\n")
        let trailingMeta = ConversationTitleResolver.parseCodexRolloutStatus(
            fromTailData: Data(completeWithTrailingMeta.utf8),
            startsMidLine: false
        )
        XCTAssertEqual(trailingMeta?.state, .idle)

        let abortedLines = [
            #"{"type":"event_msg","payload":{"type":"task_started"}}"#,
            #"{"type":"event_msg","payload":{"type":"turn_aborted"}}"#
        ].joined(separator: "\n")
        let aborted = ConversationTitleResolver.parseCodexRolloutStatus(
            fromTailData: Data(abortedLines.utf8),
            startsMidLine: false
        )
        XCTAssertEqual(aborted?.state, .idle)

        let approvalLines = [
            #"{"type":"event_msg","payload":{"type":"task_started"}}"#,
            #"{"type":"event_msg","payload":{"type":"exec_approval_request","command":["swift","test"]}}"#
        ].joined(separator: "\n")
        let approval = ConversationTitleResolver.parseCodexRolloutStatus(
            fromTailData: Data(approvalLines.utf8),
            startsMidLine: false
        )
        XCTAssertEqual(approval?.state, .waiting)
        XCTAssertEqual(approval?.pendingCommand, "swift test")

        let bootstrapLines = [
            #"{"type":"session_meta","payload":{"id":"boot-1","cwd":"/tmp/app"}}"#,
            #"{"type":"response_item","payload":{"type":"message","role":"developer","content":[{"type":"input_text","text":"system rules"}]}}"#,
            #"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"<environment_context>ctx</environment_context>"}]}}"#
        ].joined(separator: "\n")
        XCTAssertNil(
            ConversationTitleResolver.parseCodexRolloutStatus(
                fromTailData: Data(bootstrapLines.utf8),
                startsMidLine: false
            )
        )

        let truncatedLines = [
            #"broken partial prefix {"type":"event_msg","payload":{"type":"task_complete"}}"#,
            #"{"type":"event_msg","payload":{"type":"item_completed"}}"#
        ].joined(separator: "\n")
        let truncated = ConversationTitleResolver.parseCodexRolloutStatus(
            fromTailData: Data(truncatedLines.utf8),
            startsMidLine: true
        )
        XCTAssertEqual(truncated?.state, .running)
    }

    func testCodexSubagentFiltering() throws {
        XCTAssertTrue(
            ConversationTitleResolver.isCodexSubagent(
                source: #"{"subagent":{"other":"guardian"}}"#,
                threadSource: nil,
                attachedThreadParentId: nil
            )
        )
        XCTAssertFalse(
            ConversationTitleResolver.isCodexSubagent(
                source: "vscode",
                threadSource: nil,
                attachedThreadParentId: nil
            )
        )
        XCTAssertTrue(
            ConversationTitleResolver.isCodexSubagent(
                source: "vscode",
                threadSource: nil,
                attachedThreadParentId: "parent-thread-1"
            )
        )
        XCTAssertTrue(
            ConversationTitleResolver.isCodexSubagent(
                source: nil,
                threadSource: #"{"subagent":"review"}"#,
                attachedThreadParentId: nil
            )
        )

        let boolSubagent = Data(#"{"session_id":"cx-sub-1","cwd":"/tmp/r","is_subagent":true}"#.utf8)
        XCTAssertNil(HookNormalizer.normalize(source: .codex, eventName: "UserPromptSubmit", stdinData: boolSubagent))

        let dictSubagent = Data(#"{"session_id":"cx-sub-2","cwd":"/tmp/r","source":{"subagent":{"other":"guardian"}}}"#.utf8)
        XCTAssertNil(HookNormalizer.normalize(source: .codex, eventName: "PostToolUse", stdinData: dictSubagent))

        let parentSubagent = Data(#"{"session_id":"cx-sub-3","cwd":"/tmp/r","parent_thread_id":"cx-parent"}"#.utf8)
        XCTAssertNil(HookNormalizer.normalize(source: .codex, eventName: "Stop", stdinData: parentSubagent))

        let normalPayload = Data(#"{"session_id":"cx-main-1","cwd":"/tmp/r","prompt":"Fix live sync"}"#.utf8)
        let normalEvent = try XCTUnwrap(HookNormalizer.normalize(source: .codex, eventName: "UserPromptSubmit", stdinData: normalPayload))
        XCTAssertEqual(normalEvent.sessionId, "cx-main-1")
        XCTAssertEqual(normalEvent.status, .running)
    }

    func testDiscoverActiveCodexThreadsFromRolloutsAndSessionIndex() async throws {
        let fm = FileManager.default
        let tempHome = try makeTempDirectory()
        defer { try? fm.removeItem(at: tempHome) }

        let now = Date()
        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month, .day], from: now)
        let codexDir = tempHome.appendingPathComponent(".codex", isDirectory: true)
        let dayDir = codexDir
            .appendingPathComponent("sessions", isDirectory: true)
            .appendingPathComponent(String(format: "%04d", comps.year ?? 2026), isDirectory: true)
            .appendingPathComponent(String(format: "%02d", comps.month ?? 1), isDirectory: true)
            .appendingPathComponent(String(format: "%02d", comps.day ?? 1), isDirectory: true)
        try fm.createDirectory(at: dayDir, withIntermediateDirectories: true)

        let runningId = "01a2ab3d-9b0a-7343-8e6f-598878c7d905"
        let waitingId = "01a2ac2c-c712-70d2-adb3-cf67c89096b1"
        let idleId = "01a2aca6-9c17-7423-b753-afb30022d47c"
        let guardianId = "01a2ac5c-6b0c-7e82-836c-5a5db6473d51"

        let indexData = Data("""
        {"id":"\(runningId)","thread_name":"视频探针测试"}
        {"id":"\(waitingId)","thread_name":"迁移 GPT 探针"}
        {"id":"\(idleId)","thread_name":"已完工对话"}
        """.utf8)
        try indexData.write(to: codexDir.appendingPathComponent("session_index.jsonl"))

        let runningContent = [
            #"{"type":"session_meta","payload":{"id":"\#(runningId)","cwd":"/Users/suya/Projects/evaluation-platform","source":"vscode"}}"#,
            #"{"type":"event_msg","payload":{"type":"item_completed"}}"#
        ].joined(separator: "\n")
        try Data(runningContent.utf8).write(to: dayDir.appendingPathComponent("rollout-2026-12-25T11-27-51-\(runningId).jsonl"))

        let waitingContent = [
            #"{"type":"session_meta","payload":{"id":"\#(waitingId)","cwd":"/Users/suya/Projects/evaluation-platform","source":"vscode"}}"#,
            #"{"type":"event_msg","payload":{"type":"exec_approval_request","command":"git push origin main"}}"#
        ].joined(separator: "\n")
        try Data(waitingContent.utf8).write(to: dayDir.appendingPathComponent("rollout-2026-12-25T15-49-05-\(waitingId).jsonl"))

        let idleContent = [
            #"{"type":"session_meta","payload":{"id":"\#(idleId)","cwd":"/Users/suya/Projects/llm-intelligence-screening","source":"vscode"}}"#,
            #"{"type":"event_msg","payload":{"type":"task_complete"}}"#
        ].joined(separator: "\n")
        try Data(idleContent.utf8).write(to: dayDir.appendingPathComponent("rollout-2026-12-25T18-02-09-\(idleId).jsonl"))

        let guardianContent = [
            #"{"type":"session_meta","payload":{"id":"\#(guardianId)","cwd":"/Users/suya/Projects/evaluation-platform","source":{"subagent":{"other":"guardian"}}}}"#,
            #"{"type":"event_msg","payload":{"type":"item_completed"}}"#
        ].joined(separator: "\n")
        try Data(guardianContent.utf8).write(to: dayDir.appendingPathComponent("rollout-2026-12-25T16-41-07-\(guardianId).jsonl"))

        let resolver = ConversationTitleResolver(homeDirectory: tempHome, environment: [:])

        let untracked = await resolver.discoverActiveCodexThreads(now: now, trackedSessionIds: [])
        XCTAssertEqual(Set(untracked.map(\.sessionId)), Set([runningId, waitingId]))

        let runningThread = try XCTUnwrap(untracked.first(where: { $0.sessionId == runningId }))
        XCTAssertEqual(runningThread.runtimeState, .running)
        XCTAssertEqual(runningThread.title, ResolvedConversationTitle(title: "视频探针测试", source: .canonical))
        XCTAssertEqual(runningThread.cwd, "/Users/suya/Projects/evaluation-platform")

        let waitingThread = try XCTUnwrap(untracked.first(where: { $0.sessionId == waitingId }))
        XCTAssertEqual(waitingThread.runtimeState, .waiting)
        XCTAssertEqual(waitingThread.pendingCommand, "git push origin main")
        XCTAssertEqual(waitingThread.title, ResolvedConversationTitle(title: "迁移 GPT 探针", source: .canonical))

        let withTrackedIdle = await resolver.discoverActiveCodexThreads(now: now, trackedSessionIds: [idleId])
        let idleThread = try XCTUnwrap(withTrackedIdle.first(where: { $0.sessionId == idleId }))
        XCTAssertEqual(idleThread.runtimeState, .idle)
        XCTAssertEqual(idleThread.title, ResolvedConversationTitle(title: "已完工对话", source: .canonical))
    }

    #if canImport(SQLite3)
    func testCodexStateDatabaseNamePreviewAndThreadDiscovery() async throws {
        let fm = FileManager.default
        let tempHome = try makeTempDirectory()
        defer { try? fm.removeItem(at: tempHome) }

        let codexDir = tempHome.appendingPathComponent(".codex", isDirectory: true)
        let rolloutsDir = codexDir.appendingPathComponent("rollouts", isDirectory: true)
        try fm.createDirectory(at: rolloutsDir, withIntermediateDirectories: true)

        let now = Date()
        let nowSec = Int64(now.timeIntervalSince1970)
        let nowMs = nowSec * 1000

        let namedRunURL = rolloutsDir.appendingPathComponent("rollout-named.jsonl")
        let previewRunURL = rolloutsDir.appendingPathComponent("rollout-preview.jsonl")
        let guardianURL = rolloutsDir.appendingPathComponent("rollout-guardian.jsonl")
        let archivedURL = rolloutsDir.appendingPathComponent("rollout-archived.jsonl")

        try Data(#"{"type":"event_msg","payload":{"type":"item_completed"}}"#.utf8).write(to: namedRunURL)
        try Data(#"{"type":"event_msg","payload":{"type":"exec_approval_request","command":"npm test"}}"#.utf8).write(to: previewRunURL)
        try Data(#"{"type":"event_msg","payload":{"type":"item_completed"}}"#.utf8).write(to: guardianURL)
        try Data(#"{"type":"event_msg","payload":{"type":"item_completed"}}"#.utf8).write(to: archivedURL)

        let dbURL = codexDir.appendingPathComponent("state_5.sqlite")
        try executeSQL(at: dbURL, statements: [
            """
            CREATE TABLE threads (
                id TEXT PRIMARY KEY,
                rollout_path TEXT,
                updated_at INTEGER,
                updated_at_ms INTEGER,
                source TEXT,
                thread_source TEXT,
                cwd TEXT,
                name TEXT,
                title TEXT,
                preview TEXT,
                first_user_message TEXT,
                archived INTEGER,
                attached_thread_parent_id TEXT
            );
            """,
            "INSERT INTO threads VALUES ('cx-named', '\(namedRunURL.path)', \(nowSec), \(nowMs), 'vscode', NULL, '/Users/suya/Projects/eval', 'Renamed Thread Name', '', 'preview fallback', 'raw msg', 0, NULL);",
            "INSERT INTO threads VALUES ('cx-preview', '\(previewRunURL.path)', \(nowSec), \(nowMs - 5000), 'vscode', NULL, '/Users/suya/Projects/app', '', '', 'Preview Task Title', 'raw msg', 0, NULL);",
            "INSERT INTO threads VALUES ('cx-guardian', '\(guardianURL.path)', \(nowSec), \(nowMs), '{\"subagent\":{\"other\":\"guardian\"}}', NULL, '/Users/suya/Projects/eval', 'Guardian review', 'Guardian review', '', '', 0, NULL);",
            "INSERT INTO threads VALUES ('cx-archived', '\(archivedURL.path)', \(nowSec), \(nowMs), 'vscode', NULL, '/Users/suya/Projects/eval', 'Archived Thread', 'Archived Thread', '', '', 1, NULL);"
        ])

        XCTAssertEqual(
            ConversationTitleResolver.queryCodexStateDatabase(at: dbURL, sessionId: "cx-named"),
            ResolvedConversationTitle(title: "Renamed Thread Name", source: .canonical)
        )
        XCTAssertEqual(
            ConversationTitleResolver.queryCodexStateDatabase(at: dbURL, sessionId: "cx-preview"),
            ResolvedConversationTitle(title: "Preview Task Title", source: .canonical)
        )

        let resolver = ConversationTitleResolver(homeDirectory: tempHome, environment: [:])
        let discovered = await resolver.discoverActiveCodexThreads(now: now, trackedSessionIds: ["cx-archived"])
        XCTAssertEqual(Set(discovered.map(\.sessionId)), Set(["cx-named", "cx-preview"]))

        let named = try XCTUnwrap(discovered.first(where: { $0.sessionId == "cx-named" }))
        XCTAssertEqual(named.runtimeState, .running)
        XCTAssertEqual(named.title, ResolvedConversationTitle(title: "Renamed Thread Name", source: .canonical))

        let preview = try XCTUnwrap(discovered.first(where: { $0.sessionId == "cx-preview" }))
        XCTAssertEqual(preview.runtimeState, .waiting)
        XCTAssertEqual(preview.pendingCommand, "npm test")
        XCTAssertEqual(preview.title, ResolvedConversationTitle(title: "Preview Task Title", source: .canonical))
    }
    #endif

    // MARK: - Floating Panel Sizing

    func testFloatingPanelSizingPreservesResizedDimensionsAcrossCollapseExpand() throws {
        // 1. Valid vs invalid full-panel sizes
        XCTAssertFalse(FloatingPanelSizing.isValidFullPanelSize(width: 120, height: 40))
        XCTAssertFalse(FloatingPanelSizing.isValidFullPanelSize(width: .nan, height: 400))
        XCTAssertFalse(FloatingPanelSizing.isValidFullPanelSize(width: 400, height: .infinity))
        XCTAssertFalse(FloatingPanelSizing.isValidFullPanelSize(width: 278, height: 200))
        XCTAssertTrue(FloatingPanelSizing.isValidFullPanelSize(width: 280, height: 200))
        XCTAssertTrue(FloatingPanelSizing.isValidFullPanelSize(width: 520, height: 610))

        // 2. Resize recording guards
        XCTAssertFalse(
            FloatingPanelSizing.shouldRecordUserResize(
                isApplyingProgrammaticFrame: true,
                isMiniMode: false,
                currentRenderedMiniMode: false,
                width: 520,
                height: 610
            )
        )
        XCTAssertFalse(
            FloatingPanelSizing.shouldRecordUserResize(
                isApplyingProgrammaticFrame: false,
                isMiniMode: true,
                currentRenderedMiniMode: false,
                width: 520,
                height: 610
            )
        )
        XCTAssertFalse(
            FloatingPanelSizing.shouldRecordUserResize(
                isApplyingProgrammaticFrame: false,
                isMiniMode: false,
                currentRenderedMiniMode: true,
                width: 120,
                height: 40
            )
        )
        XCTAssertFalse(
            FloatingPanelSizing.shouldRecordUserResize(
                isApplyingProgrammaticFrame: false,
                isMiniMode: false,
                currentRenderedMiniMode: true,
                width: 520,
                height: 610
            )
        )
        XCTAssertFalse(
            FloatingPanelSizing.shouldRecordUserResize(
                isApplyingProgrammaticFrame: false,
                isMiniMode: false,
                currentRenderedMiniMode: false,
                width: 120,
                height: 40
            )
        )
        XCTAssertTrue(
            FloatingPanelSizing.shouldRecordUserResize(
                isApplyingProgrammaticFrame: false,
                isMiniMode: false,
                currentRenderedMiniMode: false,
                width: 520,
                height: 610
            )
        )

        // 3. Resolution precedence and screen clamping
        XCTAssertEqual(
            FloatingPanelSizing.resolveFullPanelSize(
                inMemory: FloatingPanelSize(width: 520.4, height: 610.6),
                persistedWidth: 400,
                persistedHeight: 450,
                visibleMaxWidth: 1440,
                visibleMaxHeight: 900
            ),
            FloatingPanelSize(width: 520, height: 611)
        )
        XCTAssertEqual(
            FloatingPanelSizing.resolveFullPanelSize(
                inMemory: nil,
                persistedWidth: 480,
                persistedHeight: 540,
                visibleMaxWidth: 1440,
                visibleMaxHeight: 900
            ),
            FloatingPanelSize(width: 480, height: 540)
        )
        XCTAssertEqual(
            FloatingPanelSizing.resolveFullPanelSize(
                inMemory: FloatingPanelSize(width: 120, height: 40),
                persistedWidth: 480,
                persistedHeight: 540,
                visibleMaxWidth: 1440,
                visibleMaxHeight: 900
            ),
            FloatingPanelSize(width: 480, height: 540)
        )
        XCTAssertEqual(
            FloatingPanelSizing.resolveFullPanelSize(
                inMemory: nil,
                persistedWidth: nil,
                persistedHeight: nil,
                visibleMaxWidth: 1440,
                visibleMaxHeight: 900
            ),
            FloatingPanelSizing.defaultFullSize
        )
        XCTAssertEqual(
            FloatingPanelSizing.resolveFullPanelSize(
                inMemory: FloatingPanelSize(width: 680, height: 850),
                persistedWidth: nil,
                persistedHeight: nil,
                visibleMaxWidth: 616,
                visibleMaxHeight: 516
            ),
            FloatingPanelSize(width: 600, height: 500)
        )

        // 4. AppSettings JSON round-trip preserves floatingWindowWidth / Height
        let original = AppSettings(
            isFloatingPinned: true,
            isMiniCollapsed: true,
            floatingWindowX: 120,
            floatingWindowY: 240,
            floatingWindowWidth: 520,
            floatingWindowHeight: 610
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertEqual(decoded.floatingWindowWidth, 520)
        XCTAssertEqual(decoded.floatingWindowHeight, 610)
        XCTAssertEqual(decoded, original)
    }

    // MARK: - Codex Internal / App-Generated Filtering

    func testCodexInternalAppGeneratedPromptFiltering() async throws {
        // 1. Prompt & truncated-title detection
        XCTAssertTrue(
            ConversationTitleResolver.isCodexInternalPrompt(
                "This is an app-generated request for a suggested next user message. The user did not write this prompt."
            )
        )
        XCTAssertTrue(
            ConversationTitleResolver.isCodexInternalPrompt(
                "This is an app-generated request for a..."
            )
        )
        XCTAssertTrue(
            ConversationTitleResolver.isCodexInternalPrompt(
                "  \"This is an app-generated\nrequest for a suggested next user message.\"  "
            )
        )
        XCTAssertTrue(
            ConversationTitleResolver.isCodexInternalPrompt(
                "Consolidate the supplied rollout summaries into memory_summary.md for future runs."
            )
        )
        XCTAssertTrue(
            ConversationTitleResolver.isCodexInternalPrompt(
                "Consolidate the supplied rollout summari..."
            )
        )
        XCTAssertFalse(
            ConversationTitleResolver.isCodexInternalPrompt("Fix the login redirect bug")
        )
        XCTAssertFalse(
            ConversationTitleResolver.isCodexInternalPrompt("请帮我检查一下 codex hooks")
        )
        XCTAssertFalse(ConversationTitleResolver.isCodexInternalPrompt(nil))
        XCTAssertFalse(ConversationTitleResolver.isCodexInternalPrompt("   "))

        // 2. HookNormalizer filtering (UserPromptSubmit + Stop via transcript_path)
        let fm = FileManager.default
        let tempHome = try makeTempDirectory()
        defer { try? fm.removeItem(at: tempHome) }

        let codexDir = tempHome.appendingPathComponent(".codex", isDirectory: true)
        let now = Date()
        let comps = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: now)
        let dayDir = codexDir
            .appendingPathComponent("sessions", isDirectory: true)
            .appendingPathComponent(String(format: "%04d", comps.year ?? 2026), isDirectory: true)
            .appendingPathComponent(String(format: "%02d", comps.month ?? 1), isDirectory: true)
            .appendingPathComponent(String(format: "%02d", comps.day ?? 1), isDirectory: true)
        try fm.createDirectory(at: dayDir, withIntermediateDirectories: true)

        let suggestionId = "01a30000-0000-7000-8000-000000000001"
        let memoryId = "01a30000-0000-7000-8000-000000000002"
        let realId = "01a30000-0000-7000-8000-000000000003"

        let suggestionRolloutURL = dayDir.appendingPathComponent("rollout-2026-12-28T10-00-00-\(suggestionId).jsonl")
        let memoryRolloutURL = dayDir.appendingPathComponent("rollout-2026-12-28T10-01-00-\(memoryId).jsonl")
        let realRolloutURL = dayDir.appendingPathComponent("rollout-2026-12-28T10-02-00-\(realId).jsonl")

        let suggestionRollout = [
            #"{"type":"session_meta","payload":{"id":"\#(suggestionId)","cwd":"/Users/suya/Projects/app","source":"vscode"}}"#,
            #"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"This is an app-generated request for a suggested next user message. The user did not write this prompt."}]}}"#,
            #"{"type":"event_msg","payload":{"type":"item_completed"}}"#
        ].joined(separator: "\n")
        try Data(suggestionRollout.utf8).write(to: suggestionRolloutURL)

        let memoryRollout = [
            #"{"type":"session_meta","payload":{"id":"\#(memoryId)","cwd":"/Users/suya/Projects/app","source":"vscode"}}"#,
            #"{"type":"event_msg","payload":{"type":"user_message","message":"Consolidate the supplied rollout summaries into memory_summary.md"}}"#,
            #"{"type":"event_msg","payload":{"type":"item_completed"}}"#
        ].joined(separator: "\n")
        try Data(memoryRollout.utf8).write(to: memoryRolloutURL)

        let realRollout = [
            #"{"type":"session_meta","payload":{"id":"\#(realId)","cwd":"/Users/suya/Projects/app","source":"vscode"}}"#,
            #"{"type":"event_msg","payload":{"type":"user_message","message":"Fix the login redirect bug"}}"#,
            #"{"type":"event_msg","payload":{"type":"item_completed"}}"#
        ].joined(separator: "\n")
        try Data(realRollout.utf8).write(to: realRolloutURL)

        let appGenPromptData = Data(
            #"{"session_id":"\#(suggestionId)","prompt":"This is an app-generated request for a suggested next user message. The user did not write this prompt.","cwd":"/Users/suya/Projects/app"}"#.utf8
        )
        XCTAssertNil(HookNormalizer.normalize(source: .codex, eventName: "UserPromptSubmit", stdinData: appGenPromptData))

        let memoryPromptData = Data(
            #"{"session_id":"\#(memoryId)","prompt":"Consolidate the supplied rollout summaries into memory_summary.md for future runs.","cwd":"/Users/suya/Projects/app"}"#.utf8
        )
        XCTAssertNil(HookNormalizer.normalize(source: .codex, eventName: "UserPromptSubmit", stdinData: memoryPromptData))

        let internalStopData = try JSONSerialization.data(withJSONObject: [
            "session_id": suggestionId,
            "cwd": "/Users/suya/Projects/app",
            "transcript_path": suggestionRolloutURL.path
        ])
        XCTAssertNil(HookNormalizer.normalize(source: .codex, eventName: "Stop", stdinData: internalStopData))

        let realStopData = try JSONSerialization.data(withJSONObject: [
            "session_id": realId,
            "cwd": "/Users/suya/Projects/app",
            "transcript_path": realRolloutURL.path
        ])
        let realStopEvent = try XCTUnwrap(HookNormalizer.normalize(source: .codex, eventName: "Stop", stdinData: realStopData))
        XCTAssertEqual(realStopEvent.status, .done)
        XCTAssertEqual(realStopEvent.sessionId, realId)

        // 3. Rollout-only discovery skips internal threads while keeping real active thread
        let resolver = ConversationTitleResolver(homeDirectory: tempHome, environment: [:])
        let discovered = await resolver.discoverActiveCodexThreads(now: now, trackedSessionIds: [])
        XCTAssertEqual(Set(discovered.map(\.sessionId)), Set([realId]))
    }

    #if canImport(SQLite3)
    func testCodexInternalSQLiteThreadDiscoveryFiltering() async throws {
        let fm = FileManager.default
        let tempHome = try makeTempDirectory()
        defer { try? fm.removeItem(at: tempHome) }

        let codexDir = tempHome.appendingPathComponent(".codex", isDirectory: true)
        let rolloutsDir = codexDir.appendingPathComponent("rollouts", isDirectory: true)
        try fm.createDirectory(at: rolloutsDir, withIntermediateDirectories: true)

        let now = Date()
        let nowSec = Int64(now.timeIntervalSince1970)
        let nowMs = nowSec * 1000

        let suggestionURL = rolloutsDir.appendingPathComponent("rollout-suggestion.jsonl")
        let memoryURL = rolloutsDir.appendingPathComponent("rollout-memory.jsonl")
        let realURL = rolloutsDir.appendingPathComponent("rollout-real.jsonl")

        try Data(#"{"type":"event_msg","payload":{"type":"item_completed"}}"#.utf8).write(to: suggestionURL)
        try Data(#"{"type":"event_msg","payload":{"type":"item_completed"}}"#.utf8).write(to: memoryURL)
        try Data(#"{"type":"event_msg","payload":{"type":"item_completed"}}"#.utf8).write(to: realURL)

        let dbURL = codexDir.appendingPathComponent("state_5.sqlite")
        try executeSQL(at: dbURL, statements: [
            """
            CREATE TABLE threads (
                id TEXT PRIMARY KEY,
                rollout_path TEXT,
                updated_at INTEGER,
                updated_at_ms INTEGER,
                source TEXT,
                thread_source TEXT,
                cwd TEXT,
                name TEXT,
                title TEXT,
                preview TEXT,
                first_user_message TEXT,
                archived INTEGER,
                attached_thread_parent_id TEXT
            );
            """,
            "INSERT INTO threads VALUES ('cx-suggestion', '\(suggestionURL.path)', \(nowSec), \(nowMs), 'vscode', NULL, '/Users/suya/Projects/app', '', '', 'This is an app-generated request for a suggested next user message. The user did not write this.', 'This is an app-generated request for a suggested next user message.', 0, NULL);",
            "INSERT INTO threads VALUES ('cx-memory', '\(memoryURL.path)', \(nowSec), \(nowMs), 'vscode', NULL, '/Users/suya/Projects/app', '', 'Consolidate the supplied rollout summaries into memory_summary.md', '', '', 0, NULL);",
            "INSERT INTO threads VALUES ('cx-real', '\(realURL.path)', \(nowSec), \(nowMs), 'vscode', NULL, '/Users/suya/Projects/app', 'Fix login bug', '', 'Fix login bug', 'Fix login bug', 0, NULL);"
        ])

        let resolver = ConversationTitleResolver(homeDirectory: tempHome, environment: [:])
        let discovered = await resolver.discoverActiveCodexThreads(now: now, trackedSessionIds: ["cx-suggestion"])
        XCTAssertEqual(Set(discovered.map(\.sessionId)), Set(["cx-real"]))
    }
    #endif

    // MARK: - [brownie:ignore] Prompt Marker Filtering

    func testBrownieIgnoreTagMatching() {
        XCTAssertTrue(BrownieIgnoreTag.matches("[brownie:ignore]"))
        XCTAssertTrue(BrownieIgnoreTag.matches("[Brownie:Ignore]"))
        XCTAssertTrue(BrownieIgnoreTag.matches("[BROWNIE:IGNORE]"))
        XCTAssertTrue(BrownieIgnoreTag.matches("[ brownie : ignore ]"))
        XCTAssertTrue(BrownieIgnoreTag.matches("每日巡检\n请帮我检查依赖\n[brownie:ignore]"))
        XCTAssertTrue(
            BrownieIgnoreTag.matches(
                "<USER_REQUEST>\n定期同步报表 [brownie:ignore]\n</USER_REQUEST>\n<INSTRUCTIONS>normal</INSTRUCTIONS>"
            )
        )

        // Non-matching prose and empty inputs
        XCTAssertFalse(BrownieIgnoreTag.matches("brownie ignore"))
        XCTAssertFalse(BrownieIgnoreTag.matches("[brownie:keep]"))
        XCTAssertFalse(BrownieIgnoreTag.matches("normal prompt"))
        XCTAssertFalse(BrownieIgnoreTag.matches(nil))
        XCTAssertFalse(BrownieIgnoreTag.matches("   "))

        // Bootstrap / AGENTS.md noise must not trigger false positives
        XCTAssertFalse(
            BrownieIgnoreTag.matches("# AGENTS.md\nMentioning [brownie:ignore] in rules doc")
        )
        XCTAssertFalse(
            BrownieIgnoreTag.matches(
                "<INSTRUCTIONS>\nUsers may add [brownie:ignore] to hide tasks.\n</INSTRUCTIONS>"
            )
        )
        XCTAssertFalse(
            BrownieIgnoreTag.matches(
                "<user_instructions>\nIgnore rule: [brownie:ignore]\n</user_instructions>"
            )
        )
        XCTAssertFalse(
            BrownieIgnoreTag.matches(
                "<environment_context>\n[brownie:ignore]\n</environment_context>"
            )
        )
        XCTAssertFalse(
            BrownieIgnoreTag.matches(
                "<INSTRUCTIONS>See [brownie:ignore]</INSTRUCTIONS>\n<USER_REQUEST>\nFix login bug\n</USER_REQUEST>"
            )
        )
        XCTAssertFalse(
            BrownieIgnoreTag.matches(
                "<INSTRUCTIONS>\nUse [brownie:ignore] when needed.\n</INSTRUCTIONS>\nFix checkout bug"
            )
        )
    }

    func testBrownieIgnoreTagHookAndRolloutFiltering() async throws {
        let fm = FileManager.default
        let tempHome = try makeTempDirectory()
        defer { try? fm.removeItem(at: tempHome) }

        let codexDir = tempHome.appendingPathComponent(".codex", isDirectory: true)
        let now = Date()
        let comps = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: now)
        let dayDir = codexDir
            .appendingPathComponent("sessions", isDirectory: true)
            .appendingPathComponent(String(format: "%04d", comps.year ?? 2026), isDirectory: true)
            .appendingPathComponent(String(format: "%02d", comps.month ?? 1), isDirectory: true)
            .appendingPathComponent(String(format: "%02d", comps.day ?? 1), isDirectory: true)
        try fm.createDirectory(at: dayDir, withIntermediateDirectories: true)

        let ignoredCodexId = "01a40000-0000-7000-8000-000000000001"
        let normalCodexId = "01a40000-0000-7000-8000-000000000002"
        let longIgnoredCodexId = "01a40000-0000-7000-8000-000000000003"

        let ignoredRolloutURL = dayDir.appendingPathComponent("rollout-2026-12-28T12-00-00-\(ignoredCodexId).jsonl")
        let normalRolloutURL = dayDir.appendingPathComponent("rollout-2026-12-28T12-01-00-\(normalCodexId).jsonl")
        let longIgnoredRolloutURL = dayDir.appendingPathComponent("rollout-2026-12-28T12-02-00-\(longIgnoredCodexId).jsonl")

        let ignoredRollout = [
            #"{"type":"session_meta","payload":{"id":"\#(ignoredCodexId)","cwd":"/Users/suya/Projects/app","source":"vscode"}}"#,
            ##"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"# AGENTS.md\nRules"}]}}"##,
            #"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"<environment_context>ctx</environment_context>"}]}}"#,
            #"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"每日巡检 [brownie:ignore]"}]}}"#,
            #"{"type":"event_msg","payload":{"type":"item_completed"}}"#
        ].joined(separator: "\n")
        try Data(ignoredRollout.utf8).write(to: ignoredRolloutURL)

        let normalRollout = [
            #"{"type":"session_meta","payload":{"id":"\#(normalCodexId)","cwd":"/Users/suya/Projects/app","source":"vscode"}}"#,
            ##"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"# AGENTS.md\nDocs mention [brownie:ignore]"},{"type":"input_text","text":"<INSTRUCTIONS>Example: [brownie:ignore]</INSTRUCTIONS>"}]}}"##,
            #"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"Fix login redirect bug"}]}}"#,
            #"{"type":"response_item","payload":{"type":"message","role":"assistant","content":[{"type":"text","text":"You can add [brownie:ignore] to hide a task."}]}}"#,
            #"{"type":"response_item","payload":{"type":"function_call_output","output":"[brownie:ignore]"}}"#,
            #"{"type":"event_msg","payload":{"type":"item_completed"}}"#
        ].joined(separator: "\n")
        try Data(normalRollout.utf8).write(to: normalRolloutURL)

        let filler = String(repeating: "x", count: 140_000)
        let longIgnoredRollout = [
            #"{"type":"session_meta","payload":{"id":"\#(longIgnoredCodexId)","cwd":"/Users/suya/Projects/app","source":"vscode"}}"#,
            #"{"type":"event_msg","payload":{"type":"user_message","message":"Initial normal prompt"}}"#,
            #"{"type":"response_item","payload":{"type":"function_call_output","output":"\#(filler)"}}"#,
            #"{"type":"event_msg","payload":{"type":"user_message","message":"Turn 2 now silent [brownie:ignore]"}}"#,
            #"{"type":"event_msg","payload":{"type":"item_completed"}}"#
        ].joined(separator: "\n")
        try Data(longIgnoredRollout.utf8).write(to: longIgnoredRolloutURL)

        // 1. Codex hook normalization
        let ignoredPromptData = Data(
            #"{"session_id":"\#(ignoredCodexId)","prompt":"Run cron [Brownie:Ignore]","cwd":"/Users/suya/Projects/app"}"#.utf8
        )
        XCTAssertNil(HookNormalizer.normalize(source: .codex, eventName: "UserPromptSubmit", stdinData: ignoredPromptData))

        for eventName in ["PermissionRequest", "PostToolUse", "Stop", "SessionEnd"] {
            let payload = try JSONSerialization.data(withJSONObject: [
                "session_id": ignoredCodexId,
                "cwd": "/Users/suya/Projects/app",
                "command": "npm test",
                "transcript_path": ignoredRolloutURL.path
            ])
            XCTAssertNil(
                HookNormalizer.normalize(source: .codex, eventName: eventName, stdinData: payload),
                "Expected Codex \(eventName) to be ignored via rollout tag"
            )
        }

        let normalStopData = try JSONSerialization.data(withJSONObject: [
            "session_id": normalCodexId,
            "cwd": "/Users/suya/Projects/app",
            "transcript_path": normalRolloutURL.path
        ])
        let normalStopEvent = try XCTUnwrap(HookNormalizer.normalize(source: .codex, eventName: "Stop", stdinData: normalStopData))
        XCTAssertEqual(normalStopEvent.status, .done)
        XCTAssertEqual(normalStopEvent.sessionId, normalCodexId)

        // Long (>128 KiB) multi-turn rollout tail detection
        XCTAssertTrue(ConversationTitleResolver.isCodexIgnoredRollout(at: longIgnoredRolloutURL))
        XCTAssertFalse(ConversationTitleResolver.isCodexIgnoredRollout(at: normalRolloutURL))

        // 2. Rollout-only Codex discovery skips ignored & long-ignored threads while keeping normal thread
        let resolver = ConversationTitleResolver(homeDirectory: tempHome, environment: [:])
        let discoveredCodex = await resolver.discoverActiveCodexThreads(now: now, trackedSessionIds: [])
        XCTAssertEqual(Set(discoveredCodex.map(\.sessionId)), Set([normalCodexId]))

        // 3. Antigravity hook normalization + transcript checks
        let ignoredAgId = "ag-ignored-1"
        let normalAgId = "ag-normal-1"
        let agBase = tempHome.appendingPathComponent(".gemini/antigravity/brain", isDirectory: true)
        let ignoredAgLogs = agBase.appendingPathComponent("\(ignoredAgId)/.system_generated/logs", isDirectory: true)
        let normalAgLogs = agBase.appendingPathComponent("\(normalAgId)/.system_generated/logs", isDirectory: true)
        try fm.createDirectory(at: ignoredAgLogs, withIntermediateDirectories: true)
        try fm.createDirectory(at: normalAgLogs, withIntermediateDirectories: true)

        let ignoredAgTranscript = [
            #"{"type":"USER_INPUT","source":"user","content":"Check staging logs [brownie:ignore]"}"#,
            #"{"type":"ASSISTANT_RESPONSE","source":"assistant","content":"Checking..."}"#
        ].joined(separator: "\n")
        try Data(ignoredAgTranscript.utf8).write(to: ignoredAgLogs.appendingPathComponent("transcript_full.jsonl"))

        let normalAgTranscript = [
            #"{"type":"USER_INPUT","source":"user","content":"Fix chart tooltip overflow"}"#,
            #"{"type":"ASSISTANT_RESPONSE","source":"assistant","content":"Tip: add [brownie:ignore] to skip tasks."}"#
        ].joined(separator: "\n")
        try Data(normalAgTranscript.utf8).write(to: normalAgLogs.appendingPathComponent("transcript_full.jsonl"))

        let agIgnoredPre = Data(
            #"{"conversationId":"\#(ignoredAgId)","lastUserInput":"Daily sync [brownie:ignore]","cwd":"/Users/suya/Projects/app","invocationNum":0}"#.utf8
        )
        XCTAssertNil(HookNormalizer.normalize(source: .antigravity, eventName: "PreInvocation", stdinData: agIgnoredPre))

        let agIgnoredArtifactDir = agBase.appendingPathComponent(ignoredAgId, isDirectory: true).path
        let agIgnoredAsk = try JSONSerialization.data(withJSONObject: [
            "conversationId": ignoredAgId,
            "toolCall": ["name": "ask_question", "args": ["question": "Proceed?"]],
            "artifactDirectoryPath": agIgnoredArtifactDir
        ])
        XCTAssertNil(HookNormalizer.normalize(source: .antigravity, eventName: "PreToolUse", stdinData: agIgnoredAsk))

        let agIgnoredStop = try JSONSerialization.data(withJSONObject: [
            "conversationId": ignoredAgId,
            "terminationReason": "NO_TOOL_CALL",
            "fullyIdle": true,
            "artifactDirectoryPath": agIgnoredArtifactDir
        ])
        XCTAssertNil(HookNormalizer.normalize(source: .antigravity, eventName: "Stop", stdinData: agIgnoredStop))

        let agNormalArtifactDir = agBase.appendingPathComponent(normalAgId, isDirectory: true).path
        let agNormalStop = try JSONSerialization.data(withJSONObject: [
            "conversationId": normalAgId,
            "terminationReason": "NO_TOOL_CALL",
            "fullyIdle": true,
            "artifactDirectoryPath": agNormalArtifactDir
        ])
        let agNormalEvent = try XCTUnwrap(HookNormalizer.normalize(source: .antigravity, eventName: "Stop", stdinData: agNormalStop))
        XCTAssertEqual(agNormalEvent.status, .done)
        XCTAssertEqual(agNormalEvent.sessionId, normalAgId)

        // 4. resolveMetadata & resolveMetadataBatch
        let ignoredCodexMeta = await resolver.resolveMetadata(
            TitleLookupRequest(sessionId: ignoredCodexId, source: .codex, transcriptPath: ignoredRolloutURL.path)
        )
        XCTAssertTrue(ignoredCodexMeta.isIgnored)

        let normalCodexMeta = await resolver.resolveMetadata(
            TitleLookupRequest(sessionId: normalCodexId, source: .codex, transcriptPath: normalRolloutURL.path)
        )
        XCTAssertFalse(normalCodexMeta.isIgnored)

        let batch = await resolver.resolveMetadataBatch([
            TitleLookupRequest(sessionId: ignoredCodexId, source: .codex, transcriptPath: ignoredRolloutURL.path),
            TitleLookupRequest(sessionId: normalCodexId, source: .codex, transcriptPath: normalRolloutURL.path),
            TitleLookupRequest(sessionId: ignoredAgId, source: .antigravity, transcriptPath: agIgnoredArtifactDir),
            TitleLookupRequest(sessionId: normalAgId, source: .antigravity, transcriptPath: agNormalArtifactDir)
        ])
        XCTAssertEqual(batch[ignoredCodexId]?.isIgnored, true)
        XCTAssertEqual(batch[normalCodexId]?.isIgnored, false)
        XCTAssertEqual(batch[ignoredAgId]?.isIgnored, true)
        XCTAssertEqual(batch[normalAgId]?.isIgnored, false)
    }

    #if canImport(SQLite3)
    func testBrownieIgnoreTagSQLiteDiscoveryFiltering() async throws {
        let fm = FileManager.default
        let tempHome = try makeTempDirectory()
        defer { try? fm.removeItem(at: tempHome) }

        let now = Date()
        let nowSec = Int64(now.timeIntervalSince1970)
        let nowMs = nowSec * 1000
        let isoNow = ISO8601DateFormatter().string(from: now)

        // 1. Codex state_5.sqlite
        let codexDir = tempHome.appendingPathComponent(".codex", isDirectory: true)
        let rolloutsDir = codexDir.appendingPathComponent("rollouts", isDirectory: true)
        try fm.createDirectory(at: rolloutsDir, withIntermediateDirectories: true)

        let dbIgnoredURL = rolloutsDir.appendingPathComponent("rollout-db-ignored.jsonl")
        let rolloutOnlyIgnoredURL = rolloutsDir.appendingPathComponent("rollout-only-ignored.jsonl")
        let realCodexURL = rolloutsDir.appendingPathComponent("rollout-real.jsonl")

        try Data(#"{"type":"event_msg","payload":{"type":"item_completed"}}"#.utf8).write(to: dbIgnoredURL)
        try Data([
            #"{"type":"session_meta","payload":{"id":"cx-rollout-ignored","cwd":"/Users/suya/Projects/app","source":"vscode"}}"#,
            #"{"type":"event_msg","payload":{"type":"user_message","message":"整理本周变更并发送 [brownie:ignore]"}}"#,
            #"{"type":"event_msg","payload":{"type":"item_completed"}}"#
        ].joined(separator: "\n").utf8).write(to: rolloutOnlyIgnoredURL)
        try Data([
            #"{"type":"session_meta","payload":{"id":"cx-real","cwd":"/Users/suya/Projects/app","source":"vscode"}}"#,
            #"{"type":"event_msg","payload":{"type":"user_message","message":"Fix search ranking"}}"#,
            #"{"type":"event_msg","payload":{"type":"item_completed"}}"#
        ].joined(separator: "\n").utf8).write(to: realCodexURL)

        let codexDBURL = codexDir.appendingPathComponent("state_5.sqlite")
        try executeSQL(at: codexDBURL, statements: [
            """
            CREATE TABLE threads (
                id TEXT PRIMARY KEY,
                rollout_path TEXT,
                updated_at INTEGER,
                updated_at_ms INTEGER,
                source TEXT,
                thread_source TEXT,
                cwd TEXT,
                name TEXT,
                title TEXT,
                preview TEXT,
                first_user_message TEXT,
                archived INTEGER,
                attached_thread_parent_id TEXT
            );
            """,
            "INSERT INTO threads VALUES ('cx-db-ignored', '\(dbIgnoredURL.path)', \(nowSec), \(nowMs), 'vscode', NULL, '/Users/suya/Projects/app', '每日依赖巡检', '每日依赖巡检', '每日依赖巡检', '检查 npm 过期包 [brownie:ignore]', 0, NULL);",
            "INSERT INTO threads VALUES ('cx-rollout-ignored', '\(rolloutOnlyIgnoredURL.path)', \(nowSec), \(nowMs), 'vscode', NULL, '/Users/suya/Projects/app', '周报同步', '周报同步', '整理本周变更...', '整理本周变更...', 0, NULL);",
            "INSERT INTO threads VALUES ('cx-real', '\(realCodexURL.path)', \(nowSec), \(nowMs), 'vscode', NULL, '/Users/suya/Projects/app', 'Fix search ranking', '', 'Fix search ranking', 'Fix search ranking', 0, NULL);"
        ])

        // 2. Antigravity conversation_summaries.db
        let agDir = tempHome.appendingPathComponent(".gemini/antigravity", isDirectory: true)
        let agTranscriptLogs = agDir
            .appendingPathComponent("brain/ag-transcript-ignored/.system_generated/logs", isDirectory: true)
        try fm.createDirectory(at: agTranscriptLogs, withIntermediateDirectories: true)
        try Data(
            #"{"type":"USER_INPUT","source":"user","content":"Auto triage issues [brownie:ignore]"}"#.utf8
        ).write(to: agTranscriptLogs.appendingPathComponent("transcript_full.jsonl"))

        let agDBURL = agDir.appendingPathComponent("conversation_summaries.db")
        try executeSQL(at: agDBURL, statements: [
            """
            CREATE TABLE conversation_summaries (
                conversation_id TEXT PRIMARY KEY,
                title TEXT,
                preview TEXT,
                last_modified_time TEXT,
                workspace_uris TEXT,
                status TEXT,
                parent_conversation_id TEXT,
                nesting_depth INTEGER,
                not_fully_idle INTEGER,
                killed INTEGER
            );
            """,
            "INSERT INTO conversation_summaries VALUES ('ag-preview-ignored', 'Nightly Cleanup', 'Run cleanup [brownie:ignore]', '\(isoNow)', '[\"file:///Users/suya/Projects/app\"]', 'CASCADE_RUN_STATUS_RUNNING', '', 0, 0, 0);",
            "INSERT INTO conversation_summaries VALUES ('ag-transcript-ignored', 'Auto Triage', 'Auto triage issues', '\(isoNow)', '[\"file:///Users/suya/Projects/app\"]', 'CASCADE_RUN_STATUS_RUNNING', '', 0, 0, 0);",
            "INSERT INTO conversation_summaries VALUES ('ag-real', 'Fix sidebar layout', 'Fix sidebar layout', '\(isoNow)', '[\"file:///Users/suya/Projects/app\"]', 'CASCADE_RUN_STATUS_RUNNING', '', 0, 0, 0);"
        ])

        let resolver = ConversationTitleResolver(homeDirectory: tempHome, environment: [:])

        let discoveredCodex = await resolver.discoverActiveCodexThreads(
            now: now,
            trackedSessionIds: ["cx-db-ignored", "cx-rollout-ignored"]
        )
        XCTAssertEqual(Set(discoveredCodex.map(\.sessionId)), Set(["cx-real"]))

        let rolloutIgnoredMeta = await resolver.resolveMetadata(
            TitleLookupRequest(sessionId: "cx-rollout-ignored", source: .codex, transcriptPath: nil)
        )
        XCTAssertTrue(rolloutIgnoredMeta.isIgnored)

        let discoveredAg = await resolver.discoverActiveAntigravityThreads(
            now: now,
            trackedSessionIds: ["ag-preview-ignored", "ag-transcript-ignored"]
        )
        XCTAssertEqual(Set(discoveredAg.map(\.sessionId)), Set(["ag-real"]))

        let agIgnoredMeta = await resolver.resolveMetadata(
            TitleLookupRequest(sessionId: "ag-transcript-ignored", source: .antigravity, transcriptPath: nil)
        )
        XCTAssertTrue(agIgnoredMeta.isIgnored)

        let agRealMeta = await resolver.resolveMetadata(
            TitleLookupRequest(sessionId: "ag-real", source: .antigravity, transcriptPath: nil)
        )
        XCTAssertFalse(agRealMeta.isIgnored)
    }
    #endif

    // MARK: - Codex Memory Writing Agent Filtering

    func testCodexMemoryWritingAgentFiltering() async throws {
        // 1. Prompt detection (positives + non-matching user prose)
        XCTAssertTrue(ConversationTitleResolver.isCodexInternalPrompt("Memory Writing Agent: Phase 1 (Single Rollout)"))
        XCTAssertTrue(ConversationTitleResolver.isCodexInternalPrompt("# Memory Writing Agent: Phase 2 (Consolidation)"))
        XCTAssertTrue(ConversationTitleResolver.isCodexInternalPrompt("Memory Writing Agent…"))
        XCTAssertTrue(ConversationTitleResolver.isCodexInternalPrompt("Memory Writing Agent..."))
        XCTAssertTrue(ConversationTitleResolver.isCodexInternalPrompt("Memory Writing Agent"))
        XCTAssertTrue(
            ConversationTitleResolver.isCodexInternalPrompt(
                "You are a Memory Writing Agent. Your job: consolidate raw memories and rollout summaries."
            )
        )
        XCTAssertTrue(
            ConversationTitleResolver.isCodexInternalPrompt(
                "Consolidate the following rollout summaries into memory_summary.md"
            )
        )
        XCTAssertFalse(ConversationTitleResolver.isCodexInternalPrompt("让 memory writing agent 也不出现在 brownie 列表里"))
        XCTAssertFalse(ConversationTitleResolver.isCodexInternalPrompt("Memory Writing Agent 为什么还会出现"))
        XCTAssertFalse(ConversationTitleResolver.isCodexInternalPrompt("Fix memory writing agent bug"))

        // 2. Internal source / thread_source detection
        XCTAssertTrue(ConversationTitleResolver.isCodexInternalSource(source: #"{"internal":"memory_consolidation"}"#, threadSource: nil))
        XCTAssertTrue(ConversationTitleResolver.isCodexInternalSource(source: "internal", threadSource: nil))
        XCTAssertTrue(ConversationTitleResolver.isCodexInternalSource(source: nil, threadSource: "memory_consolidation"))
        XCTAssertTrue(ConversationTitleResolver.isCodexInternalSource(source: "MemoryConsolidation", threadSource: nil))
        XCTAssertTrue(ConversationTitleResolver.isCodexInternalSource(source: "memory_writing", threadSource: nil))
        XCTAssertFalse(ConversationTitleResolver.isCodexInternalSource(source: "vscode", threadSource: nil))
        XCTAssertFalse(ConversationTitleResolver.isCodexInternalSource(source: nil, threadSource: nil))

        // 3. Memory workspace cwd detection
        let customEnv = ["CODEX_HOME": "/tmp/custom-codex-home"]
        XCTAssertTrue(ConversationTitleResolver.isCodexInternalMemoryCwd("~/.codex/memories"))
        XCTAssertTrue(ConversationTitleResolver.isCodexInternalMemoryCwd("/Users/suya/.codex/memories_v2"))
        XCTAssertTrue(ConversationTitleResolver.isCodexInternalMemoryCwd("/Users/suya/.codex/memories/rollout_summaries"))
        XCTAssertTrue(ConversationTitleResolver.isCodexInternalMemoryCwd("/tmp/custom-codex-home/memories", environment: customEnv))
        XCTAssertFalse(ConversationTitleResolver.isCodexInternalMemoryCwd("/Users/suya/Projects/memories"))
        XCTAssertFalse(ConversationTitleResolver.isCodexInternalMemoryCwd("/Users/suya/.codex/skills"))

        // 4. HookNormalizer filtering + rollout discovery
        let fm = FileManager.default
        let tempHome = try makeTempDirectory()
        defer { try? fm.removeItem(at: tempHome) }

        let now = Date()
        let comps = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: now)
        let dayDir = tempHome
            .appendingPathComponent(".codex/sessions", isDirectory: true)
            .appendingPathComponent(String(format: "%04d", comps.year ?? 2026), isDirectory: true)
            .appendingPathComponent(String(format: "%02d", comps.month ?? 1), isDirectory: true)
            .appendingPathComponent(String(format: "%02d", comps.day ?? 1), isDirectory: true)
        try fm.createDirectory(at: dayDir, withIntermediateDirectories: true)

        let phase1Id = "01a50000-0000-7000-8000-000000000001"
        let phase2Id = "01a50000-0000-7000-8000-000000000002"
        let realId = "01a50000-0000-7000-8000-000000000003"

        let phase1URL = dayDir.appendingPathComponent("rollout-2026-12-30T08-00-00-\(phase1Id).jsonl")
        let phase2URL = dayDir.appendingPathComponent("rollout-2026-12-30T08-01-00-\(phase2Id).jsonl")
        let realURL = dayDir.appendingPathComponent("rollout-2026-12-30T08-02-00-\(realId).jsonl")

        let phase1Rollout = [
            #"{"type":"session_meta","payload":{"id":"\#(phase1Id)","cwd":"/Users/suya/Projects/app","source":"vscode"}}"#,
            ##"{"type":"response_item","payload":{"type":"message","role":"developer","content":[{"type":"input_text","text":"# Memory Writing Agent: Phase 1 (Single Rollout)\nYou are a Memory Writing Agent. Your job: convert raw agent rollouts."}]}}"##,
            #"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"<environment_context>ctx</environment_context>"}]}}"#,
            #"{"type":"event_msg","payload":{"type":"item_completed"}}"#
        ].joined(separator: "\n")
        try Data(phase1Rollout.utf8).write(to: phase1URL)

        let phase2Rollout = [
            #"{"type":"session_meta","payload":{"id":"\#(phase2Id)","cwd":"/Users/suya/.codex/memories_v2","source":{"internal":"memory_consolidation"}}}"#,
            #"{"type":"event_msg","payload":{"type":"user_message","message":"Update memory_summary.md"}}"#,
            #"{"type":"event_msg","payload":{"type":"item_completed"}}"#
        ].joined(separator: "\n")
        try Data(phase2Rollout.utf8).write(to: phase2URL)

        let realRollout = [
            #"{"type":"session_meta","payload":{"id":"\#(realId)","cwd":"/Users/suya/Projects/Brownie","source":"vscode"}}"#,
            #"{"type":"event_msg","payload":{"type":"user_message","message":"让 memory writing agent 也不出现在 brownie 列表里"}}"#,
            #"{"type":"event_msg","payload":{"type":"item_completed"}}"#
        ].joined(separator: "\n")
        try Data(realRollout.utf8).write(to: realURL)

        // Hook checks
        XCTAssertNil(
            HookNormalizer.normalize(
                source: .codex,
                eventName: "UserPromptSubmit",
                stdinData: Data(#"{"session_id":"cx-mwa-1","prompt":"Memory Writing Agent: Phase 2 (Consolidation)","cwd":"/Users/suya/Projects/app"}"#.utf8)
            )
        )
        XCTAssertNil(
            HookNormalizer.normalize(
                source: .codex,
                eventName: "UserPromptSubmit",
                stdinData: Data(#"{"session_id":"cx-mwa-2","prompt":"run","cwd":"/Users/suya/.codex/memories"}"#.utf8)
            )
        )
        XCTAssertNil(
            HookNormalizer.normalize(
                source: .codex,
                eventName: "Stop",
                stdinData: Data(#"{"session_id":"cx-mwa-3","source":{"internal":"memory_consolidation"},"cwd":"/Users/suya/Projects/app"}"#.utf8)
            )
        )
        XCTAssertNil(
            HookNormalizer.normalize(
                source: .codex,
                eventName: "Stop",
                stdinData: Data(#"{"session_id":"cx-mwa-4","thread_source":"memory_consolidation","cwd":"/Users/suya/Projects/app"}"#.utf8)
            )
        )

        let phase1StopData = try JSONSerialization.data(withJSONObject: [
            "session_id": phase1Id,
            "cwd": "/Users/suya/Projects/app",
            "prompt": "non-empty follow-up",
            "transcript_path": phase1URL.path
        ])
        XCTAssertNil(HookNormalizer.normalize(source: .codex, eventName: "Stop", stdinData: phase1StopData))

        let realPromptData = try JSONSerialization.data(withJSONObject: [
            "session_id": realId,
            "cwd": "/Users/suya/Projects/Brownie",
            "prompt": "让 memory writing agent 也不出现在 brownie 列表里",
            "transcript_path": realURL.path
        ])
        let realEvent = try XCTUnwrap(HookNormalizer.normalize(source: .codex, eventName: "UserPromptSubmit", stdinData: realPromptData))
        XCTAssertEqual(realEvent.sessionId, realId)
        XCTAssertEqual(realEvent.status, .running)

        // Discovery check
        let resolver = ConversationTitleResolver(homeDirectory: tempHome, environment: [:])
        let discovered = await resolver.discoverActiveCodexThreads(now: now, trackedSessionIds: [])
        XCTAssertEqual(Set(discovered.map(\.sessionId)), Set([realId]))
    }

    #if canImport(SQLite3)
    func testCodexMemoryWritingAgentSQLiteFiltering() async throws {
        let fm = FileManager.default
        let tempHome = try makeTempDirectory()
        defer { try? fm.removeItem(at: tempHome) }

        let codexDir = tempHome.appendingPathComponent(".codex", isDirectory: true)
        let rolloutsDir = codexDir.appendingPathComponent("rollouts", isDirectory: true)
        try fm.createDirectory(at: rolloutsDir, withIntermediateDirectories: true)

        let now = Date()
        let nowSec = Int64(now.timeIntervalSince1970)
        let nowMs = nowSec * 1000

        let srcURL = rolloutsDir.appendingPathComponent("rollout-mem-src.jsonl")
        let threadSrcURL = rolloutsDir.appendingPathComponent("rollout-mem-thread-src.jsonl")
        let cwdURL = rolloutsDir.appendingPathComponent("rollout-mem-cwd.jsonl")
        let nameURL = rolloutsDir.appendingPathComponent("rollout-mem-name.jsonl")
        let realURL = rolloutsDir.appendingPathComponent("rollout-mem-real.jsonl")

        for url in [srcURL, threadSrcURL, cwdURL, nameURL, realURL] {
            try Data(#"{"type":"event_msg","payload":{"type":"item_completed"}}"#.utf8).write(to: url)
        }

        let dbURL = codexDir.appendingPathComponent("state_5.sqlite")
        try executeSQL(at: dbURL, statements: [
            """
            CREATE TABLE threads (
                id TEXT PRIMARY KEY,
                rollout_path TEXT,
                updated_at INTEGER,
                updated_at_ms INTEGER,
                source TEXT,
                thread_source TEXT,
                cwd TEXT,
                name TEXT,
                title TEXT,
                preview TEXT,
                first_user_message TEXT,
                archived INTEGER,
                attached_thread_parent_id TEXT
            );
            """,
            "INSERT INTO threads VALUES ('cx-mem-src', '\(srcURL.path)', \(nowSec), \(nowMs), '{\"internal\":\"memory_consolidation\"}', NULL, '/Users/suya/Projects/app', 'Memory Job', 'Memory Job', '', '', 0, NULL);",
            "INSERT INTO threads VALUES ('cx-mem-thread-src', '\(threadSrcURL.path)', \(nowSec), \(nowMs), 'vscode', 'memory_consolidation', '/Users/suya/Projects/app', 'Custom Name', '', '', '', 0, NULL);",
            "INSERT INTO threads VALUES ('cx-mem-cwd', '\(cwdURL.path)', \(nowSec), \(nowMs), 'vscode', NULL, '/Users/suya/.codex/memories_v2', 'Custom Name 2', '', '', '', 0, NULL);",
            "INSERT INTO threads VALUES ('cx-mem-name', '\(nameURL.path)', \(nowSec), \(nowMs), 'vscode', NULL, '/Users/suya/Projects/app', 'Memory Writing Agent: Phase 2 (Consolidation)', '', '', '', 0, NULL);",
            "INSERT INTO threads VALUES ('cx-real', '\(realURL.path)', \(nowSec), \(nowMs), 'vscode', NULL, '/Users/suya/Projects/Brownie', 'Fix sidebar bug', '', 'Fix sidebar bug', 'Fix sidebar bug', 0, NULL);"
        ])

        let resolver = ConversationTitleResolver(homeDirectory: tempHome, environment: [:])
        let discovered = await resolver.discoverActiveCodexThreads(
            now: now,
            trackedSessionIds: ["cx-mem-src", "cx-mem-thread-src", "cx-mem-cwd", "cx-mem-name"]
        )
        XCTAssertEqual(Set(discovered.map(\.sessionId)), Set(["cx-real"]))

        for id in ["cx-mem-src", "cx-mem-thread-src", "cx-mem-cwd"] {
            let meta = await resolver.resolveMetadata(
                TitleLookupRequest(sessionId: id, source: .codex, transcriptPath: nil)
            )
            XCTAssertTrue(meta.isIgnored, "Expected \(id) to be marked ignored in resolveMetadata")
        }

        let realMeta = await resolver.resolveMetadata(
            TitleLookupRequest(sessionId: "cx-real", source: .codex, transcriptPath: nil)
        )
        XCTAssertFalse(realMeta.isIgnored)
    }
    #endif

    // MARK: - Test Helpers

    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("brownie-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func loadJSON(_ url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data, options: []) as? [String: Any])
    }
}
