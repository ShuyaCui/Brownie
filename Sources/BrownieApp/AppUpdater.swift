import AppKit
import BrownieCore
import CryptoKit
import Foundation

enum UpdateState: Equatable, Sendable {
    case idle
    case checking
    case upToDate(checkedAt: Date)
    case available(UpdateManifest)
    case downloading(UpdateManifest)
    case installing(UpdateManifest)
    case failed(String)
}

private enum AppUpdaterError: Error, Sendable {
    case invalidDownloadURL
    case invalidChecksum
    case downloadFailed
    case checksumMismatch
    case extractionFailed
    case invalidBundle

    var localizedMessage: String {
        switch self {
        case .invalidDownloadURL:
            return "更新地址无效，已取消下载"
        case .invalidChecksum:
            return "更新校验信息无效，已取消下载"
        case .downloadFailed:
            return "下载安装包失败，请检查网络后重试"
        case .checksumMismatch:
            return "安装包校验失败，已取消更新"
        case .extractionFailed:
            return "解压安装包失败，已取消更新"
        case .invalidBundle:
            return "安装包结构不完整，已取消更新"
        }
    }
}

@MainActor
final class AppUpdater {
    let currentVersion: AppVersionInfo
    let manifestURL: URL

    init(
        currentVersion: AppVersionInfo = AppUpdater.readCurrentVersion(),
        manifestURL: URL = URL(string: UpdateComparator.defaultManifestURLString)!
    ) {
        self.currentVersion = currentVersion
        self.manifestURL = manifestURL
    }

    nonisolated static func readCurrentVersion(bundle: Bundle = .main) -> AppVersionInfo {
        let info = bundle.infoDictionary ?? [:]
        let rawVersion = (info["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let version = (rawVersion?.isEmpty == false) ? rawVersion! : "0.1.0"

        let build: Int
        if let buildStr = info["CFBundleVersion"] as? String,
           let parsed = Int(buildStr.trimmingCharacters(in: .whitespacesAndNewlines)) {
            build = parsed
        } else if let buildNum = info["CFBundleVersion"] as? NSNumber {
            build = buildNum.intValue
        } else {
            build = 0
        }

        let commit = (info["BrownieGitCommit"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        return AppVersionInfo(version: version, build: build, commit: commit)
    }

    func checkForUpdates(manual: Bool) async -> UpdateState {
        var request = URLRequest(url: manifestURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 12
        request.setValue("Brownie/\(currentVersion.version)", forHTTPHeaderField: "User-Agent")

        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        do {
            let (data, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse,
                  httpResponse.statusCode == 200 else {
                return manual ? .failed("检查更新失败，请确认网络可访问 GitHub") : .idle
            }
            let manifest = try JSONDecoder().decode(UpdateManifest.self, from: data)
            if UpdateComparator.isNewer(manifest: manifest, current: currentVersion) {
                return .available(manifest)
            }
            return .upToDate(checkedAt: Date())
        } catch {
            return manual ? .failed("检查更新失败，请确认网络可访问 GitHub") : .idle
        }
    }

    func installUpdate(
        _ manifest: UpdateManifest,
        onStateChange: @MainActor (UpdateState) -> Void,
        onBeforeTerminate: @MainActor () -> Void
    ) async -> UpdateState {
        guard UpdateComparator.isAllowedDownloadURL(manifest.downloadURL),
              let downloadURL = URL(string: manifest.downloadURL.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return .failed(AppUpdaterError.invalidDownloadURL.localizedMessage)
        }
        guard UpdateComparator.isValidSHA256Hex(manifest.sha256) else {
            return .failed(AppUpdaterError.invalidChecksum.localizedMessage)
        }

        onStateChange(.downloading(manifest))

        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("brownie-update-\(UUID().uuidString)", isDirectory: true)
        let expectedSHA256 = manifest.sha256.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let userAgent = "Brownie/\(currentVersion.version)"

        let extractedAppURL: URL
        do {
            extractedAppURL = try await Task.detached(priority: .userInitiated) {
                try await Self.downloadVerifyAndExtract(
                    from: downloadURL,
                    expectedSHA256: expectedSHA256,
                    userAgent: userAgent,
                    stagingDir: stagingDir
                )
            }.value
        } catch let error as AppUpdaterError {
            Self.cleanupDirectory(stagingDir)
            return .failed(error.localizedMessage)
        } catch {
            Self.cleanupDirectory(stagingDir)
            return .failed(AppUpdaterError.downloadFailed.localizedMessage)
        }

        onStateChange(.installing(manifest))

        guard let destinationAppURL = Self.resolveDestinationAppURL() else {
            Self.cleanupDirectory(stagingDir)
            return .failed("无权限写入 /Applications，请手动安装")
        }

        let scriptURL = stagingDir.appendingPathComponent("apply_update.sh")
        do {
            try Self.writeSwapScript(to: scriptURL)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
            process.arguments = [
                "/bin/bash",
                scriptURL.path,
                String(ProcessInfo.processInfo.processIdentifier),
                extractedAppURL.path,
                destinationAppURL.path,
                stagingDir.path
            ]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
        } catch {
            Self.cleanupDirectory(stagingDir)
            return .failed("启动更新安装器失败，请稍后重试")
        }

        onBeforeTerminate()
        NSApplication.shared.terminate(nil)
        return .installing(manifest)
    }

    // MARK: - Detached Download, Verification & Extraction

    nonisolated private static func downloadVerifyAndExtract(
        from downloadURL: URL,
        expectedSHA256: String,
        userAgent: String,
        stagingDir: URL
    ) async throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        var request = URLRequest(url: downloadURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 60
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 180
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let (tempFileURL, response) = try await session.download(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw AppUpdaterError.downloadFailed
        }

        let zipURL = stagingDir.appendingPathComponent("Brownie.zip")
        if fm.fileExists(atPath: zipURL.path) {
            try fm.removeItem(at: zipURL)
        }
        try fm.moveItem(at: tempFileURL, to: zipURL)

        let actualSHA256 = try sha256Hex(of: zipURL)
        guard actualSHA256 == expectedSHA256 else {
            throw AppUpdaterError.checksumMismatch
        }

        let extractDir = stagingDir.appendingPathComponent("extracted", isDirectory: true)
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)

        let dittoExit = try runTool(
            executablePath: "/usr/bin/ditto",
            arguments: ["-xk", zipURL.path, extractDir.path]
        )
        guard dittoExit == 0 else {
            throw AppUpdaterError.extractionFailed
        }

        let appURL = extractDir.appendingPathComponent("Brownie.app", isDirectory: true)
        let mainBinURL = appURL.appendingPathComponent("Contents/MacOS/Brownie")
        let hookBinURL = appURL.appendingPathComponent("Contents/Helpers/brownie-hook")
        guard fm.isExecutableFile(atPath: mainBinURL.path),
              fm.isExecutableFile(atPath: hookBinURL.path) else {
            throw AppUpdaterError.invalidBundle
        }

        // Best-effort quarantine cleanup for downloaded ad-hoc signed bundle.
        _ = try? runTool(
            executablePath: "/usr/bin/xattr",
            arguments: ["-dr", "com.apple.quarantine", appURL.path]
        )

        return appURL
    }

    nonisolated private static func sha256Hex(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var hasher = SHA256()
        let chunkSize = 65_536
        while true {
            let chunk = try handle.read(upToCount: chunkSize) ?? Data()
            if chunk.isEmpty {
                break
            }
            hasher.update(data: chunk)
        }

        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    nonisolated private static func runTool(executablePath: String, arguments: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    // MARK: - Swap Script & Destination

    private static func resolveDestinationAppURL() -> URL? {
        let fm = FileManager.default
        let currentBundleURL = Bundle.main.bundleURL
        if currentBundleURL.pathExtension.lowercased() == "app" {
            let parentDir = currentBundleURL.deletingLastPathComponent()
            if fm.isWritableFile(atPath: parentDir.path) {
                return currentBundleURL
            }
        }

        let applicationsDir = URL(fileURLWithPath: "/Applications", isDirectory: true)
        if fm.isWritableFile(atPath: applicationsDir.path) {
            return applicationsDir.appendingPathComponent("Brownie.app", isDirectory: true)
        }

        return nil
    }

    private static func writeSwapScript(to scriptURL: URL) throws {
        let script = """
        #!/usr/bin/env bash
        set -euo pipefail

        OLD_PID="$1"
        SRC_APP="$2"
        DST_APP="$3"
        STAGING_DIR="$4"
        PREV_APP="${DST_APP}.brownie-prev"

        for _ in $(seq 1 50); do
            if ! kill -0 "$OLD_PID" 2>/dev/null; then
                break
            fi
            sleep 0.1
        done

        /usr/bin/xattr -cr "$SRC_APP" 2>/dev/null || true

        rm -rf "$PREV_APP"
        if [ -e "$DST_APP" ]; then
            mv "$DST_APP" "$PREV_APP"
        fi

        if ! mv "$SRC_APP" "$DST_APP"; then
            if [ -e "$PREV_APP" ]; then
                mv "$PREV_APP" "$DST_APP" || true
            fi
            rm -rf "$STAGING_DIR"
            exit 1
        fi

        rm -rf "$PREV_APP"
        rm -rf "$STAGING_DIR"
        /usr/bin/codesign --force --deep --sign - "$DST_APP" 2>/dev/null || true
        /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DST_APP" 2>/dev/null || true
        /usr/bin/touch "$DST_APP" 2>/dev/null || true
        /usr/bin/mdimport "$DST_APP" 2>/dev/null || true
        /usr/bin/open -n "$DST_APP"
        """
        try Data(script.utf8).write(to: scriptURL, options: .atomic)
        try FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: Int16(0o700))],
            ofItemAtPath: scriptURL.path
        )
    }

    nonisolated private static func cleanupDirectory(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }
}
