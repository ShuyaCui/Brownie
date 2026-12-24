import BrownieCore
import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Inspects `git diff --numstat` and untracked files off the main thread with a strict timeout.
enum GitDiffInspector {
    private static let gitExecutablePath = "/usr/bin/git"
    private static let maxStdoutBytes = 1_048_576
    private static let maxUntrackedFiles = 50
    private static let maxUntrackedFileBytes = 262_144

    private struct CommandResult: Sendable {
        let exitCode: Int32
        let stdout: Data
        let timedOut: Bool
    }

    static func inspect(
        cwd: String,
        timeoutSeconds: TimeInterval = 2.0
    ) async -> (files: [DiffFileStat], totalAdded: Int, totalDeleted: Int) {
        let expandedCwd = (cwd.trimmingCharacters(in: .whitespacesAndNewlines) as NSString)
            .expandingTildeInPath
        guard !expandedCwd.isEmpty else {
            return ([], 0, 0)
        }

        let effectiveTimeout = max(0.05, timeoutSeconds)

        return await Task.detached(priority: .utility) { () -> (files: [DiffFileStat], totalAdded: Int, totalDeleted: Int) in
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: expandedCwd, isDirectory: &isDirectory),
                  isDirectory.boolValue,
                  FileManager.default.isExecutableFile(atPath: gitExecutablePath) else {
                return ([], 0, 0)
            }

            let deadline = Date().addingTimeInterval(effectiveTimeout)

            var diffResult = runGit(
                arguments: ["-c", "core.quotepath=false", "-C", expandedCwd, "diff", "--numstat", "HEAD"],
                deadline: deadline
            )

            if diffResult.timedOut {
                return ([], 0, 0)
            }

            if diffResult.exitCode != 0 {
                // Fallback for repositories with an unborn HEAD (initial commit not created yet).
                diffResult = runGit(
                    arguments: ["-c", "core.quotepath=false", "-C", expandedCwd, "diff", "--numstat"],
                    deadline: deadline
                )
                if diffResult.timedOut || diffResult.exitCode != 0 {
                    return ([], 0, 0)
                }
            }

            var files = parseNumstat(diffResult.stdout)
            var seenPaths = Set(files.map(\.path))

            let remainingForStatus = deadline.timeIntervalSinceNow
            if remainingForStatus > 0.05 {
                let statusResult = runGit(
                    arguments: ["-c", "core.quotepath=false", "-C", expandedCwd, "status", "--porcelain"],
                    deadline: deadline
                )
                if !statusResult.timedOut && statusResult.exitCode == 0 {
                    let untracked = parseUntrackedPaths(statusResult.stdout)
                    var inspectedCount = 0
                    for relativePath in untracked {
                        if inspectedCount >= maxUntrackedFiles || Date() >= deadline {
                            break
                        }
                        guard !relativePath.hasSuffix("/"),
                              seenPaths.insert(relativePath).inserted else {
                            continue
                        }
                        let fileURL = URL(fileURLWithPath: expandedCwd)
                            .appendingPathComponent(relativePath)
                        let addedLines = countLinesIfSmallTextFile(at: fileURL)
                        files.append(DiffFileStat(path: relativePath, added: addedLines, deleted: 0))
                        inspectedCount += 1
                    }
                }
            }

            let totalAdded = files.reduce(0) { $0 + $1.added }
            let totalDeleted = files.reduce(0) { $0 + $1.deleted }
            return (files, totalAdded, totalDeleted)
        }.value
    }

    // MARK: - Subprocess Execution

    private static func runGit(arguments: [String], deadline: Date) -> CommandResult {
        let remaining = deadline.timeIntervalSinceNow
        guard remaining > 0 else {
            return CommandResult(exitCode: -1, stdout: Data(), timedOut: true)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: gitExecutablePath)
        process.arguments = arguments

        let stdoutPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_OPTIONAL_LOCKS"] = "0"
        process.environment = env

        let box = ProcessBox(process: process)

        do {
            try process.run()
        } catch {
            return CommandResult(exitCode: -1, stdout: Data(), timedOut: false)
        }

        let timeoutQueue = DispatchQueue.global(qos: .utility)
        let terminateItem = DispatchWorkItem {
            box.terminateIfRunning()
        }
        let killItem = DispatchWorkItem {
            box.forceKillIfRunning()
        }

        timeoutQueue.asyncAfter(deadline: .now() + remaining, execute: terminateItem)
        timeoutQueue.asyncAfter(deadline: .now() + remaining + 0.2, execute: killItem)

        var stdoutData = Data()
        let readHandle = stdoutPipe.fileHandleForReading
        do {
            while let chunk = try readHandle.read(upToCount: 16_384), !chunk.isEmpty {
                if stdoutData.count < maxStdoutBytes {
                    let spaceLeft = maxStdoutBytes - stdoutData.count
                    stdoutData.append(chunk.prefix(spaceLeft))
                }
            }
        } catch {
            // Stop reading on pipe error; process.waitUntilExit() below completes cleanup.
        }

        process.waitUntilExit()
        box.markFinished()
        terminateItem.cancel()
        killItem.cancel()

        return CommandResult(
            exitCode: process.terminationStatus,
            stdout: stdoutData,
            timedOut: box.didTimeout
        )
    }

    // MARK: - Parsing Helpers

    private static func parseNumstat(_ data: Data) -> [DiffFileStat] {
        guard let output = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
              !output.isEmpty else {
            return []
        }

        var results: [DiffFileStat] = []
        for rawLine in output.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = rawLine.last == "\r" ? rawLine.dropLast() : rawLine
            let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3 else { continue }

            let added = parseNumstatCount(parts[0])
            let deleted = parseNumstatCount(parts[1])
            let path = unquoteGitPathIfNeeded(String(parts[2]))
            guard !path.isEmpty else { continue }

            results.append(DiffFileStat(path: path, added: added, deleted: deleted))
        }
        return results
    }

    private static func parseNumstatCount(_ token: Substring) -> Int {
        if token == "-" {
            return 0
        }
        return max(0, Int(token) ?? 0)
    }

    private static func parseUntrackedPaths(_ data: Data) -> [String] {
        guard let output = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
              !output.isEmpty else {
            return []
        }

        var paths: [String] = []
        for rawLine in output.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = rawLine.last == "\r" ? rawLine.dropLast() : rawLine
            guard line.hasPrefix("?? "), line.count > 3 else { continue }
            let pathStart = line.index(line.startIndex, offsetBy: 3)
            let path = unquoteGitPathIfNeeded(String(line[pathStart...]))
            if !path.isEmpty {
                paths.append(path)
            }
        }
        return paths.sorted()
    }

    private static func unquoteGitPathIfNeeded(_ raw: String) -> String {
        guard raw.count >= 2, raw.first == "\"", raw.last == "\"" else {
            return raw
        }
        let inner = String(raw.dropFirst().dropLast())
        return inner
            .replacingOccurrences(of: "\\\\", with: "\\")
            .replacingOccurrences(of: "\\\"", with: "\"")
    }

    private static func countLinesIfSmallTextFile(at url: URL) -> Int {
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: url.path),
              (attrs[.type] as? FileAttributeType) == .typeRegular else {
            return 0
        }
        if let fileSize = attrs[.size] as? NSNumber, fileSize.intValue > maxUntrackedFileBytes {
            return 0
        }
        guard let data = try? Data(contentsOf: url),
              !data.isEmpty,
              data.count <= maxUntrackedFileBytes else {
            return 0
        }
        // Treat files containing NUL bytes as binary (0/0).
        if data.contains(0) {
            return 0
        }

        var newlineCount = 0
        for byte in data where byte == 0x0A {
            newlineCount += 1
        }
        if data.last != 0x0A {
            newlineCount += 1
        }
        return newlineCount
    }
}

private final class ProcessBox: @unchecked Sendable {
    private let lock = NSLock()
    private let process: Process
    private var finished = false
    private var timedOut = false

    init(process: Process) {
        self.process = process
    }

    var didTimeout: Bool {
        lock.lock()
        defer { lock.unlock() }
        return timedOut
    }

    func markFinished() {
        lock.lock()
        finished = true
        lock.unlock()
    }

    func terminateIfRunning() {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return }
        timedOut = true
        if process.isRunning {
            process.terminate()
        }
    }

    func forceKillIfRunning() {
        lock.lock()
        defer { lock.unlock() }
        guard !finished, timedOut, process.isRunning else { return }
        let pid = process.processIdentifier
        if pid > 0 {
            _ = kill(pid, SIGKILL)
        }
    }
}
