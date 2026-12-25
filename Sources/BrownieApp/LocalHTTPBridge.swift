import BrownieCore
import Foundation
import Network

/// Loopback-only (`127.0.0.1`) HTTP/1.1 bridge backed by `Network.framework`.
/// All mutable state and callbacks are isolated on a private serial queue.
final class LocalHTTPBridge: @unchecked Sendable {
    let config: BridgeConfig

    private let queue = DispatchQueue(label: "com.brownie.http.bridge")

    private var _onStateChange: (@MainActor @Sendable (Bool, Int, Bool) -> Void)?
    private var _onEvent: (@MainActor @Sendable (HookEvent) -> Void)?
    private var _onSnapshot: (@MainActor @Sendable ([HookEvent], String?) -> Void)?

    private var listener: NWListener?
    private var isListening: Bool = false
    private var activeConnections: [ObjectIdentifier: NWConnection] = [:]
    private var lastHeartbeatAt: Date?
    private var pendingFocus: (url: String, expiresAt: Date)?

    private static let maxRequestBytes = BridgeHTTPRequest.maxBodyBytes + 16_384
    private static let focusTTLSeconds: TimeInterval = 5.0
    private static let heartbeatTimeoutSeconds: TimeInterval = 10.0

    var onStateChange: (@MainActor @Sendable (Bool, Int, Bool) -> Void)? {
        get { queue.sync { _onStateChange } }
        set { queue.sync { _onStateChange = newValue } }
    }

    var onEvent: (@MainActor @Sendable (HookEvent) -> Void)? {
        get { queue.sync { _onEvent } }
        set { queue.sync { _onEvent = newValue } }
    }

    var onSnapshot: (@MainActor @Sendable ([HookEvent], String?) -> Void)? {
        get { queue.sync { _onSnapshot } }
        set { queue.sync { _onSnapshot = newValue } }
    }

    init(config: BridgeConfig) {
        self.config = config
    }

    deinit {
        listener?.cancel()
        for connection in activeConnections.values {
            connection.cancel()
        }
        activeConnections.removeAll()
    }

    func start() {
        queue.async { [weak self] in
            self?.startOnQueue()
        }
    }

    func stop() {
        queue.sync {
            stopOnQueue()
        }
    }

    func enqueueFocus(url: String) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let expiresAt = Date().addingTimeInterval(Self.focusTTLSeconds)
        queue.sync {
            pendingFocus = (url: trimmed, expiresAt: expiresAt)
        }
    }

    func isExtensionRecentlyActive() -> Bool {
        queue.sync {
            isExtensionRecentlyActiveOnQueue()
        }
    }

    func isCurrentlyListening() -> Bool {
        queue.sync {
            isListening
        }
    }

    // MARK: - Queue-Isolated Lifecycle

    private func startOnQueue() {
        guard listener == nil, !isListening else { return }

        let fallbackPort = NWEndpoint.Port(integerLiteral: UInt16(BridgeConfig.defaultPort))
        let endpointPort: NWEndpoint.Port
        if let portValue = UInt16(exactly: config.port),
           portValue > 0,
           let parsedPort = NWEndpoint.Port(rawValue: portValue) {
            endpointPort = parsedPort
        } else {
            endpointPort = fallbackPort
        }

        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: .ipv4(.loopback),
            port: endpointPort
        )
        parameters.allowLocalEndpointReuse = true

        let newListener: NWListener
        do {
            newListener = try NWListener(using: parameters)
        } catch {
            isListening = false
            notifyStateChangeOnQueue(listening: false, port: config.port, isExtensionConnected: false)
            return
        }

        listener = newListener

        newListener.stateUpdateHandler = { [weak self, weak newListener] state in
            guard let self, let newListener else { return }
            self.handleListenerState(state, from: newListener)
        }

        newListener.newConnectionHandler = { [weak self] connection in
            self?.handleNewConnection(connection)
        }

        newListener.start(queue: queue)
    }

    private func stopOnQueue() {
        let existingListener = listener
        listener = nil
        let hadState = isListening || existingListener != nil || lastHeartbeatAt != nil
        isListening = false
        lastHeartbeatAt = nil
        pendingFocus = nil

        let connections = Array(activeConnections.values)
        activeConnections.removeAll()

        existingListener?.stateUpdateHandler = nil
        existingListener?.newConnectionHandler = nil
        existingListener?.cancel()
        for connection in connections {
            connection.stateUpdateHandler = nil
            connection.cancel()
        }

        if hadState || _onStateChange != nil {
            notifyStateChangeOnQueue(listening: false, port: config.port, isExtensionConnected: false)
        }
    }

    private func handleListenerState(_ state: NWListener.State, from sourceListener: NWListener) {
        guard listener === sourceListener else { return }

        switch state {
        case .ready:
            isListening = true
            let actualPort = sourceListener.port.map { Int($0.rawValue) } ?? config.port
            notifyStateChangeOnQueue(
                listening: true,
                port: actualPort,
                isExtensionConnected: isExtensionRecentlyActiveOnQueue()
            )
        case .failed:
            isListening = false
            listener = nil
            sourceListener.stateUpdateHandler = nil
            sourceListener.newConnectionHandler = nil
            sourceListener.cancel()
            notifyStateChangeOnQueue(listening: false, port: config.port, isExtensionConnected: false)
        case .waiting:
            if isListening {
                isListening = false
                notifyStateChangeOnQueue(
                    listening: false,
                    port: config.port,
                    isExtensionConnected: isExtensionRecentlyActiveOnQueue()
                )
            }
        case .cancelled:
            isListening = false
            listener = nil
            sourceListener.stateUpdateHandler = nil
            sourceListener.newConnectionHandler = nil
            notifyStateChangeOnQueue(listening: false, port: config.port, isExtensionConnected: false)
        case .setup:
            break
        @unknown default:
            break
        }
    }

    // MARK: - Connection Handling

    private func handleNewConnection(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        activeConnections[id] = connection

        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.removeConnection(id: id)
            default:
                break
            }
        }

        connection.start(queue: queue)
        receiveNextChunk(on: connection, id: id, buffer: Data())
    }

    private func receiveNextChunk(on connection: NWConnection, id: ObjectIdentifier, buffer: Data) {
        let remainingAllowance = max(1, min(65_536, Self.maxRequestBytes - buffer.count + 1))

        connection.receive(minimumIncompleteLength: 1, maximumLength: remainingAllowance) { [weak self] content, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }

            if error != nil {
                connection.cancel()
                self.removeConnection(id: id)
                return
            }

            var nextBuffer = buffer
            if let content, !content.isEmpty {
                nextBuffer.append(content)
            }

            let exceededLimit = nextBuffer.count > Self.maxRequestBytes
            if exceededLimit || BridgeHTTPRequest.isCompleteHTTPRequest(nextBuffer) || isComplete {
                if nextBuffer.isEmpty {
                    connection.cancel()
                    self.removeConnection(id: id)
                    return
                }
                let responseData = self.handleRawRequest(nextBuffer, exceededLimit: exceededLimit)
                self.sendResponse(responseData, on: connection, id: id)
                return
            }

            self.receiveNextChunk(on: connection, id: id, buffer: nextBuffer)
        }
    }

    private func handleRawRequest(_ raw: Data, exceededLimit: Bool) -> Data {
        if exceededLimit {
            return BridgeProtocol.makeHTTPResponse(
                statusCode: 413,
                statusText: "Payload Too Large",
                jsonObject: ["ok": false, "error": "payload_too_large"],
                corsOrigin: nil
            )
        }

        guard let request = BridgeHTTPRequest.parse(raw) else {
            return BridgeProtocol.makeHTTPResponse(
                statusCode: 400,
                statusText: "Bad Request",
                jsonObject: ["ok": false, "error": "invalid_request"],
                corsOrigin: nil
            )
        }

        return routeRequest(request)
    }

    private func routeRequest(_ request: BridgeHTTPRequest) -> Data {
        let corsOrigin = BridgeProtocol.corsOrigin(for: request)

        if request.method == "OPTIONS" {
            return BridgeProtocol.makeHTTPResponse(
                statusCode: 204,
                statusText: "No Content",
                jsonObject: nil,
                corsOrigin: corsOrigin
            )
        }

        if request.method == "GET" && request.path == "/v1/health" {
            return BridgeProtocol.makeHTTPResponse(
                statusCode: 200,
                statusText: "OK",
                jsonObject: [
                    "ok": true,
                    "app": "Brownie",
                    "version": "0.1.0"
                ],
                corsOrigin: corsOrigin
            )
        }

        guard BridgeProtocol.isAuthorized(request: request, expectedToken: config.token) else {
            return BridgeProtocol.makeHTTPResponse(
                statusCode: 401,
                statusText: "Unauthorized",
                jsonObject: ["ok": false, "error": "unauthorized"],
                corsOrigin: corsOrigin
            )
        }

        switch (request.method, request.path) {
        case ("POST", "/v1/event"):
            guard let payload = try? JSONDecoder().decode(BridgeEventPayload.self, from: request.body),
                  let event = payload.toHookEvent() else {
                return BridgeProtocol.makeHTTPResponse(
                    statusCode: 400,
                    statusText: "Bad Request",
                    jsonObject: ["ok": false, "error": "invalid_payload"],
                    corsOrigin: corsOrigin
                )
            }
            if let callback = _onEvent {
                Task { @MainActor in
                    callback(event)
                }
            }
            return BridgeProtocol.makeHTTPResponse(
                statusCode: 200,
                statusText: "OK",
                jsonObject: ["ok": true],
                corsOrigin: corsOrigin
            )

        case ("POST", "/v1/snapshot"):
            guard let payload = try? JSONDecoder().decode(BridgeSnapshotPayload.self, from: request.body) else {
                return BridgeProtocol.makeHTTPResponse(
                    statusCode: 400,
                    statusText: "Bad Request",
                    jsonObject: ["ok": false, "error": "invalid_payload"],
                    corsOrigin: corsOrigin
                )
            }
            let wasActive = isExtensionRecentlyActiveOnQueue()
            lastHeartbeatAt = Date()
            let focusURL = popPendingFocusOnQueue()
            let events = payload.toHookEvents()
            let clientApp = payload.clientApp

            if let callback = _onSnapshot {
                Task { @MainActor in
                    callback(events, clientApp)
                }
            }
            if !wasActive {
                notifyStateChangeOnQueue(
                    listening: isListening,
                    port: config.port,
                    isExtensionConnected: true
                )
            }

            var responseBody: [String: Any] = ["ok": true]
            if let focusURL {
                responseBody["focusUrl"] = focusURL
            }
            return BridgeProtocol.makeHTTPResponse(
                statusCode: 200,
                statusText: "OK",
                jsonObject: responseBody,
                corsOrigin: corsOrigin
            )

        case ("GET", "/v1/focus-poll"):
            let wasActive = isExtensionRecentlyActiveOnQueue()
            lastHeartbeatAt = Date()
            let focusURL = popPendingFocusOnQueue()

            if !wasActive {
                notifyStateChangeOnQueue(
                    listening: isListening,
                    port: config.port,
                    isExtensionConnected: true
                )
            }

            var responseBody: [String: Any] = ["ok": true]
            if let focusURL {
                responseBody["focusUrl"] = focusURL
            }
            return BridgeProtocol.makeHTTPResponse(
                statusCode: 200,
                statusText: "OK",
                jsonObject: responseBody,
                corsOrigin: corsOrigin
            )

        default:
            return BridgeProtocol.makeHTTPResponse(
                statusCode: 404,
                statusText: "Not Found",
                jsonObject: ["ok": false, "error": "not_found"],
                corsOrigin: corsOrigin
            )
        }
    }

    private func sendResponse(_ data: Data, on connection: NWConnection, id: ObjectIdentifier) {
        connection.send(content: data, completion: .contentProcessed { [weak self] _ in
            connection.cancel()
            self?.removeConnection(id: id)
        })
    }

    private func removeConnection(id: ObjectIdentifier) {
        activeConnections.removeValue(forKey: id)
    }

    // MARK: - Helpers (Queue-Isolated)

    private func isExtensionRecentlyActiveOnQueue(now: Date = Date()) -> Bool {
        guard let lastHeartbeatAt else { return false }
        return now.timeIntervalSince(lastHeartbeatAt) <= Self.heartbeatTimeoutSeconds
    }

    private func popPendingFocusOnQueue(now: Date = Date()) -> String? {
        guard let pending = pendingFocus else { return nil }
        pendingFocus = nil
        guard pending.expiresAt >= now else { return nil }
        return pending.url
    }

    private func notifyStateChangeOnQueue(listening: Bool, port: Int, isExtensionConnected: Bool) {
        guard let callback = _onStateChange else { return }
        Task { @MainActor in
            callback(listening, port, isExtensionConnected)
        }
    }
}
