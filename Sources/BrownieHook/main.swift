import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
import BrownieCore

private let maxStdinBytes = 2 * 1024 * 1024
private let debugEnabled = ProcessInfo.processInfo.environment["BROWNIE_DEBUG"] == "1"

private func debugLog(_ message: String) {
    guard debugEnabled else { return }
    let line = "[brownie-hook] \(message)\n"
    line.withCString { cStr in
        _ = fputs(cStr, stderr)
    }
}

private func parseArguments(_ args: [String]) -> (source: AgentSource?, eventName: String?) {
    var sourceRaw: String?
    var eventRaw: String?

    var index = 1
    while index < args.count {
        let arg = args[index]
        if arg == "--source", index + 1 < args.count {
            sourceRaw = args[index + 1]
            index += 2
            continue
        }
        if arg.hasPrefix("--source=") {
            sourceRaw = String(arg.dropFirst("--source=".count))
            index += 1
            continue
        }
        if arg == "--event", index + 1 < args.count {
            eventRaw = args[index + 1]
            index += 2
            continue
        }
        if arg.hasPrefix("--event=") {
            eventRaw = String(arg.dropFirst("--event=".count))
            index += 1
            continue
        }
        index += 1
    }

    let source = sourceRaw.flatMap { AgentSource(rawValue: $0.lowercased()) }
    return (source, eventRaw)
}

private func readStdin(maxBytes: Int) -> Data {
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 16_384)

    while data.count < maxBytes {
        let remaining = maxBytes - data.count
        let requestCount = min(buffer.count, remaining)
        let bytesRead = buffer.withUnsafeMutableBytes { rawBuffer -> Int in
            guard let base = rawBuffer.baseAddress else { return 0 }
            return read(STDIN_FILENO, base, requestCount)
        }
        if bytesRead > 0 {
            data.append(contentsOf: buffer[..<bytesRead])
        } else if bytesRead == 0 {
            break
        } else {
            let err = errno
            if err == EINTR {
                continue
            }
            debugLog("stdin read error: \(err)")
            break
        }
    }

    return data
}

private func writeStdout(_ bytes: Data) {
    guard !bytes.isEmpty else { return }
    bytes.withUnsafeBytes { rawBuffer in
        guard let base = rawBuffer.baseAddress, rawBuffer.count > 0 else { return }
        _ = fwrite(base, 1, rawBuffer.count, stdout)
    }
    _ = fflush(stdout)
}

let (source, eventName) = parseArguments(CommandLine.arguments)
let stdinData = readStdin(maxBytes: maxStdinBytes)

guard let source = source else {
    debugLog("missing or invalid --source argument")
    exit(0)
}

let effectiveEventName = eventName ?? ""
let outputBytes = HookOutput.stdoutBytes(source: source, eventName: effectiveEventName)
writeStdout(outputBytes)

let detectedClientApp = DeepLinkBuilder.detectClientApp(fromEnvironment: ProcessInfo.processInfo.environment)

if let event = HookNormalizer.normalize(
    source: source,
    eventName: effectiveEventName,
    stdinData: stdinData,
    clientApp: detectedClientApp
) {
    let sent = SocketClient.send(event: event, timeoutMs: 80)
    if !sent {
        debugLog("socket send failed for \(source.rawValue)/\(event.eventName)")
    }
} else {
    debugLog("event ignored or malformed payload for \(source.rawValue)/\(effectiveEventName)")
}

exit(0)
