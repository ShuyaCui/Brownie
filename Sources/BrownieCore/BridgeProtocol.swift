import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public struct BridgeConfig: Codable, Sendable, Equatable {
    public let port: Int
    public let token: String

    public static let defaultPort = 47821

    public static var defaultFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".brownie/bridge.json")
    }

    public init(port: Int, token: String) {
        self.port = port
        self.token = token
    }

    public static func loadOrCreate(
        at url: URL = defaultFileURL,
        preferredPort: Int = defaultPort
    ) -> BridgeConfig {
        let fm = FileManager.default
        if let data = try? Data(contentsOf: url),
           let existing = try? JSONDecoder().decode(BridgeConfig.self, from: data),
           (1...65535).contains(existing.port) {
            let trimmedToken = existing.token.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedToken.isEmpty {
                return BridgeConfig(port: existing.port, token: trimmedToken)
            }
        }

        let resolvedPort = (1...65535).contains(preferredPort) ? preferredPort : defaultPort
        let token = generateHexToken(byteCount: 16)
        let config = BridgeConfig(port: resolvedPort, token: token)

        let parentURL = url.deletingLastPathComponent()
        try? fm.createDirectory(
            at: parentURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        _ = chmod(parentURL.path, 0o700)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if var encoded = try? encoder.encode(config) {
            encoded.append(0x0A)
            let tmpURL = parentURL.appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
            if fm.createFile(atPath: tmpURL.path, contents: nil, attributes: [.posixPermissions: 0o600]) {
                _ = chmod(tmpURL.path, 0o600)
                if (try? encoded.write(to: tmpURL, options: [])) != nil {
                    if rename(tmpURL.path, url.path) == 0 {
                        _ = chmod(url.path, 0o600)
                    } else {
                        try? fm.removeItem(at: tmpURL)
                    }
                } else {
                    try? fm.removeItem(at: tmpURL)
                }
            } else if (try? encoded.write(to: url, options: .atomic)) != nil {
                _ = chmod(url.path, 0o600)
            }
        }

        return config
    }

    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)

    private static func generateHexToken(byteCount: Int) -> String {
        var rng = SystemRandomNumberGenerator()
        var output: [UInt8] = []
        output.reserveCapacity(byteCount * 2)
        for _ in 0..<byteCount {
            let byte = UInt8.random(in: 0...255, using: &rng)
            output.append(hexDigits[Int(byte >> 4)])
            output.append(hexDigits[Int(byte & 0x0F)])
        }
        return String(decoding: output, as: UTF8.self)
    }
}

public struct BridgeHTTPRequest: Sendable, Equatable {
    public let method: String
    public let path: String
    public let headers: [String: String]
    public let body: Data

    public static let maxBodyBytes = 512 * 1024
    private static let headerSeparator = Data([0x0D, 0x0A, 0x0D, 0x0A])

    public init(method: String, path: String, headers: [String: String], body: Data) {
        self.method = method
        self.path = path
        self.headers = headers
        self.body = body
    }

    public static func isCompleteHTTPRequest(_ raw: Data) -> Bool {
        guard let separatorRange = raw.range(of: headerSeparator) else {
            return false
        }

        let headerData = raw[raw.startIndex..<separatorRange.lowerBound]
        let bodyCount = raw.distance(from: separatorRange.upperBound, to: raw.endIndex)
        if bodyCount > maxBodyBytes {
            return true
        }

        guard let headerText = String(data: Data(headerData), encoding: .utf8),
              let headers = parseHeaders(from: headerText).headers else {
            return true
        }

        if let rawContentLength = headers["content-length"] {
            guard let contentLength = Int(rawContentLength), contentLength >= 0 else {
                return true
            }
            if contentLength > maxBodyBytes {
                return true
            }
            return bodyCount >= contentLength
        }

        return true
    }

    public static func parse(_ raw: Data) -> BridgeHTTPRequest? {
        guard let separatorRange = raw.range(of: headerSeparator) else {
            return nil
        }

        let headerData = raw[raw.startIndex..<separatorRange.lowerBound]
        let rawBody = raw[separatorRange.upperBound..<raw.endIndex]
        guard rawBody.count <= maxBodyBytes,
              let headerText = String(data: Data(headerData), encoding: .utf8) else {
            return nil
        }

        let parsedHeaderBlock = parseHeaders(from: headerText)
        guard let requestLine = parsedHeaderBlock.requestLine,
              let headers = parsedHeaderBlock.headers else {
            return nil
        }

        let requestParts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard requestParts.count == 3,
              requestParts[2].hasPrefix("HTTP/") else {
            return nil
        }

        let method = String(requestParts[0]).uppercased()
        guard !method.isEmpty else {
            return nil
        }

        let rawTarget = String(requestParts[1])
        guard !rawTarget.isEmpty else {
            return nil
        }
        let path: String
        if let queryIndex = rawTarget.firstIndex(where: { $0 == "?" || $0 == "#" }) {
            path = String(rawTarget[..<queryIndex])
        } else {
            path = rawTarget
        }
        guard !path.isEmpty else {
            return nil
        }

        let body: Data
        if let rawContentLength = headers["content-length"] {
            guard let contentLength = Int(rawContentLength),
                  contentLength >= 0,
                  contentLength <= maxBodyBytes,
                  rawBody.count >= contentLength else {
                return nil
            }
            body = Data(rawBody.prefix(contentLength))
        } else {
            body = Data(rawBody)
        }

        return BridgeHTTPRequest(method: method, path: path, headers: headers, body: body)
    }

    private static func parseHeaders(from headerText: String) -> (requestLine: String?, headers: [String: String]?) {
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first, !requestLine.isEmpty else {
            return (nil, nil)
        }

        var headers: [String: String] = [:]
        headers.reserveCapacity(max(0, lines.count - 1))

        for line in lines.dropFirst() {
            guard let colonIndex = line.firstIndex(of: ":") else {
                return (requestLine, nil)
            }
            let name = line[..<colonIndex].trimmingCharacters(in: .whitespaces).lowercased()
            guard !name.isEmpty,
                  !name.contains(where: { $0.isWhitespace }) else {
                return (requestLine, nil)
            }
            let value = line[line.index(after: colonIndex)...].trimmingCharacters(in: .whitespaces)
            if name == "content-length", let existing = headers[name], existing != value {
                return (requestLine, nil)
            }
            headers[name] = value
        }

        return (requestLine, headers)
    }
}

public struct BridgeEventPayload: Codable, Sendable, Equatable {
    public let source: String?
    public let sessionId: String
    public let title: String?
    public let status: String
    public let pendingCommand: String?
    public let summary: String?
    public let cwd: String?
    public let deepLinkURL: String?
    public let clientApp: String?
    public let isRemote: Bool?

    public init(
        source: String? = nil,
        sessionId: String,
        title: String? = nil,
        status: String,
        pendingCommand: String? = nil,
        summary: String? = nil,
        cwd: String? = nil,
        deepLinkURL: String? = nil,
        clientApp: String? = nil,
        isRemote: Bool? = nil
    ) {
        self.source = source
        self.sessionId = sessionId
        self.title = title
        self.status = status
        self.pendingCommand = pendingCommand
        self.summary = summary
        self.cwd = cwd
        self.deepLinkURL = deepLinkURL
        self.clientApp = clientApp
        self.isRemote = isRemote
    }

    public func toHookEvent(
        defaultSource: AgentSource = .antigravity,
        defaultClientApp: String? = nil,
        now: Date = Date()
    ) -> HookEvent? {
        guard let trimmedSessionId = BridgeProtocol.nonEmpty(sessionId),
              let mappedStatus = BridgeProtocol.mapStatus(status) else {
            return nil
        }

        let resolvedSource: AgentSource
        if let rawSource = BridgeProtocol.nonEmpty(source)?.lowercased(),
           let parsedSource = AgentSource(rawValue: rawSource) {
            resolvedSource = parsedSource
        } else {
            resolvedSource = defaultSource
        }

        let trimmedTitle = BridgeProtocol.nonEmpty(title)
        let trimmedClientApp = BridgeProtocol.nonEmpty(clientApp) ?? BridgeProtocol.nonEmpty(defaultClientApp)

        return HookEvent(
            source: resolvedSource,
            eventName: "Bridge.\(mappedStatus.rawValue)",
            sessionId: trimmedSessionId,
            cwd: BridgeProtocol.nonEmpty(cwd),
            promptText: trimmedTitle,
            pendingCommand: BridgeProtocol.nonEmpty(pendingCommand),
            summary: BridgeProtocol.nonEmpty(summary),
            status: mappedStatus,
            timestamp: now,
            shouldUpdateTitle: trimmedTitle != nil,
            clientApp: trimmedClientApp,
            deepLinkURL: BridgeProtocol.nonEmpty(deepLinkURL),
            isRemote: isRemote ?? true,
            conversationTitle: trimmedTitle
        )
    }
}

public struct BridgeSnapshotPayload: Codable, Sendable, Equatable {
    public let source: String?
    public let clientApp: String?
    public let sessions: [BridgeEventPayload]

    public init(
        source: String? = nil,
        clientApp: String? = nil,
        sessions: [BridgeEventPayload] = []
    ) {
        self.source = source
        self.clientApp = clientApp
        self.sessions = sessions
    }

    public func toHookEvents(now: Date = Date()) -> [HookEvent] {
        let defaultSource: AgentSource
        if let rawSource = BridgeProtocol.nonEmpty(source)?.lowercased(),
           let parsedSource = AgentSource(rawValue: rawSource) {
            defaultSource = parsedSource
        } else {
            defaultSource = .antigravity
        }
        let resolvedClientApp = BridgeProtocol.nonEmpty(clientApp)
        return sessions.compactMap {
            $0.toHookEvent(defaultSource: defaultSource, defaultClientApp: resolvedClientApp, now: now)
        }
    }
}

public enum BridgeProtocol {
    private static let allowedExtensionPrefixes = [
        "chrome-extension://",
        "edge-extension://",
        "moz-extension://"
    ]

    private static let allowedWebOrigins = [
        "https://antigravity.google.com",
        "http://127.0.0.1",
        "http://localhost"
    ]

    public static func isAuthorized(request: BridgeHTTPRequest, expectedToken: String) -> Bool {
        guard !expectedToken.isEmpty else {
            return false
        }

        let headerMatch: Bool
        if let directToken = request.headers["x-brownie-token"] {
            headerMatch = constantTimeEquals(directToken, expectedToken)
        } else {
            headerMatch = false
        }

        let bearerMatch: Bool
        if let auth = request.headers["authorization"],
           auth.count >= 7,
           auth.prefix(7).lowercased() == "bearer " {
            let bearerToken = String(auth.dropFirst(7)).trimmingCharacters(in: .whitespaces)
            bearerMatch = constantTimeEquals(bearerToken, expectedToken)
        } else {
            bearerMatch = false
        }

        return headerMatch || bearerMatch
    }

    public static func corsOrigin(for request: BridgeHTTPRequest) -> String? {
        guard let origin = nonEmpty(request.headers["origin"]),
              !origin.contains("\r"),
              !origin.contains("\n") else {
            return nil
        }

        let lowered = origin.lowercased()

        for prefix in allowedExtensionPrefixes where lowered.hasPrefix(prefix) {
            let host = lowered.dropFirst(prefix.count)
            guard !host.isEmpty,
                  !host.contains(where: { $0.isWhitespace || $0 == "/" || $0 == "@" || $0 == "?" || $0 == "#" }) else {
                return nil
            }
            return origin
        }

        for allowed in allowedWebOrigins {
            if lowered == allowed {
                return origin
            }
            let prefixWithPort = allowed + ":"
            if lowered.hasPrefix(prefixWithPort) {
                let portText = String(lowered.dropFirst(prefixWithPort.count))
                if !portText.isEmpty,
                   portText.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }),
                   let port = Int(portText),
                   (1...65535).contains(port) {
                    return origin
                }
            }
        }

        return nil
    }

    public static func makeHTTPResponse(
        statusCode: Int,
        statusText: String,
        jsonObject: [String: Any]?,
        corsOrigin: String?
    ) -> Data {
        let body: Data
        if let jsonObject = jsonObject,
           let serialized = try? JSONSerialization.data(withJSONObject: jsonObject, options: [.sortedKeys]) {
            body = serialized
        } else {
            body = Data()
        }

        let safeStatusText = statusText
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")

        var lines: [String] = [
            "HTTP/1.1 \(statusCode) \(safeStatusText)",
            "Content-Type: application/json; charset=utf-8",
            "Content-Length: \(body.count)",
            "Connection: close"
        ]

        if let corsOrigin = nonEmpty(corsOrigin),
           !corsOrigin.contains("\r"),
           !corsOrigin.contains("\n") {
            lines.append("Access-Control-Allow-Origin: \(corsOrigin)")
            lines.append("Access-Control-Allow-Methods: GET, POST, OPTIONS")
            lines.append("Access-Control-Allow-Headers: Content-Type, X-Brownie-Token, Authorization")
            lines.append("Vary: Origin")
        }

        let headerBlock = lines.joined(separator: "\r\n") + "\r\n\r\n"
        var response = Data(headerBlock.utf8)
        response.append(body)
        return response
    }

    fileprivate static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    fileprivate static func mapStatus(_ rawStatus: String) -> AgentStatus? {
        guard let normalized = nonEmpty(rawStatus)?.lowercased() else {
            return nil
        }
        switch normalized {
        case "running":
            return .running
        case "waiting":
            return .waiting
        case "done":
            return .done
        case "error":
            return .error
        case "ended":
            return .ended
        default:
            return nil
        }
    }

    private static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        guard !a.isEmpty, a.count == b.count else {
            return false
        }
        var diff: UInt8 = 0
        for index in 0..<a.count {
            diff |= a[index] ^ b[index]
        }
        return diff == 0
    }
}
