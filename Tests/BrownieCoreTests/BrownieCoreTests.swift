import XCTest
import Foundation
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
        let sessionEndEntries = installedHooks?["SessionEnd"] as? [[String: Any]]
        let brownieSessionEndHook = sessionEndEntries?.last?["hooks"] as? [[String: Any]]
        XCTAssertEqual(brownieSessionEndHook?.first?["timeout"] as? Int, 3)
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
