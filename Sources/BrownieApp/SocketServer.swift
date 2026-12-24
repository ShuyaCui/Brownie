import BrownieCore
import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Background POSIX `AF_UNIX` stream server accepting newline-delimited ISO-8601 `HookEvent` JSON frames.
final class SocketServer: @unchecked Sendable {
    let socketPath: String

    private let lifecycleLock = NSLock()
    private let acceptQueue = DispatchQueue(label: "com.brownie.socket.accept", qos: .utility)
    private let clientQueue = DispatchQueue(
        label: "com.brownie.socket.client",
        qos: .utility,
        attributes: .concurrent
    )

    private var isRunning: Bool = false
    private var listenFD: Int32 = -1
    private var wakeReadFD: Int32 = -1
    private var wakeWriteFD: Int32 = -1
    private var didBindSocket: Bool = false
    private var acceptGroup: DispatchGroup?

    private static let readChunkBytes = 4_096
    private static let maxConnectionBytes = SocketProtocol.maxFrameBytes * 4
    private static let clientTimeoutSeconds = 2

    init(socketPath: String = SocketProtocol.defaultSocketPath) {
        self.socketPath = socketPath
    }

    deinit {
        stop()
    }

    func start(onEvent: @escaping @Sendable (HookEvent) -> Void) {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }

        guard !isRunning else { return }
        guard SocketProtocol.validateSunPath(socketPath) else { return }

        let parentURL = URL(fileURLWithPath: socketPath).deletingLastPathComponent()
        let defaultDirPath = SocketProtocol.defaultSocketDirectoryURL.standardizedFileURL.path
        do {
            if parentURL.standardizedFileURL.path == defaultDirPath {
                try SocketProtocol.ensureSocketDirectory(at: parentURL)
            } else if !FileManager.default.fileExists(atPath: parentURL.path) {
                try SocketProtocol.ensureSocketDirectory(at: parentURL)
            }
        } catch {
            return
        }

        guard Self.unlinkStaleSocketIfSafe(at: socketPath) else {
            return
        }

        let serverFD = socket(AF_UNIX, SOCK_STREAM, 0)
        guard serverFD >= 0 else { return }
        Self.configureNoSigPipe(serverFD)
        Self.setCloseOnExec(serverFD)

        guard Self.setNonBlocking(serverFD) else {
            _ = close(serverFD)
            return
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        #if canImport(Darwin)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        #endif
        let utf8 = Array(socketPath.utf8)
        withUnsafeMutableBytes(of: &addr.sun_path) { rawBuffer in
            rawBuffer.copyBytes(from: utf8)
            rawBuffer[utf8.count] = 0
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bindResult = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                bind(serverFD, sockPtr, addrLen)
            }
        }
        guard bindResult == 0 else {
            _ = close(serverFD)
            return
        }

        guard chmod(socketPath, 0o600) == 0 else {
            _ = close(serverFD)
            _ = unlink(socketPath)
            return
        }

        guard listen(serverFD, 64) == 0 else {
            _ = close(serverFD)
            _ = unlink(socketPath)
            return
        }

        var pipeFDs: [Int32] = [-1, -1]
        guard pipe(&pipeFDs) == 0 else {
            _ = close(serverFD)
            _ = unlink(socketPath)
            return
        }

        let readPipeFD = pipeFDs[0]
        let writePipeFD = pipeFDs[1]
        Self.setCloseOnExec(readPipeFD)
        Self.setCloseOnExec(writePipeFD)
        _ = Self.setNonBlocking(readPipeFD)
        _ = Self.setNonBlocking(writePipeFD)

        let group = DispatchGroup()
        group.enter()

        listenFD = serverFD
        wakeReadFD = readPipeFD
        wakeWriteFD = writePipeFD
        didBindSocket = true
        acceptGroup = group
        isRunning = true

        let queueForClients = clientQueue
        acceptQueue.async {
            defer { group.leave() }
            Self.runAcceptLoop(
                listenFD: serverFD,
                wakeReadFD: readPipeFD,
                clientQueue: queueForClients,
                onEvent: onEvent
            )
        }
    }

    func stop() {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }

        guard isRunning else { return }
        isRunning = false

        if wakeWriteFD >= 0 {
            var signalByte: UInt8 = 1
            _ = write(wakeWriteFD, &signalByte, 1)
        }

        if let group = acceptGroup {
            group.wait()
            acceptGroup = nil
        }

        if listenFD >= 0 {
            _ = close(listenFD)
            listenFD = -1
        }
        if wakeReadFD >= 0 {
            _ = close(wakeReadFD)
            wakeReadFD = -1
        }
        if wakeWriteFD >= 0 {
            _ = close(wakeWriteFD)
            wakeWriteFD = -1
        }
        if didBindSocket {
            _ = unlink(socketPath)
            didBindSocket = false
        }
    }

    // MARK: - Accept & Client Handling

    private static func runAcceptLoop(
        listenFD: Int32,
        wakeReadFD: Int32,
        clientQueue: DispatchQueue,
        onEvent: @escaping @Sendable (HookEvent) -> Void
    ) {
        let stopMask = Int16(POLLIN | POLLHUP | POLLERR | POLLNVAL)

        while true {
            var pfds: [pollfd] = [
                pollfd(fd: listenFD, events: Int16(POLLIN), revents: 0),
                pollfd(fd: wakeReadFD, events: Int16(POLLIN), revents: 0)
            ]

            let ready = poll(&pfds, 2, -1)
            if ready < 0 {
                if errno == EINTR {
                    continue
                }
                break
            }

            if (pfds[1].revents & stopMask) != 0 {
                break
            }

            if (pfds[0].revents & Int16(POLLERR | POLLNVAL)) != 0 {
                break
            }

            guard (pfds[0].revents & Int16(POLLIN)) != 0 else {
                continue
            }

            while true {
                let clientFD = accept(listenFD, nil, nil)
                if clientFD < 0 {
                    let err = errno
                    if err == EINTR {
                        continue
                    }
                    if err == EAGAIN || err == EWOULDBLOCK {
                        break
                    }
                    return
                }

                Self.configureNoSigPipe(clientFD)
                Self.setCloseOnExec(clientFD)
                Self.setReceiveTimeout(clientFD, seconds: clientTimeoutSeconds)

                clientQueue.async {
                    Self.handleClient(fd: clientFD, onEvent: onEvent)
                }
            }
        }
    }

    private static func handleClient(
        fd: Int32,
        onEvent: @escaping @Sendable (HookEvent) -> Void
    ) {
        defer {
            _ = close(fd)
        }

        let deadline = Date().addingTimeInterval(TimeInterval(clientTimeoutSeconds))
        var chunk = [UInt8](repeating: 0, count: readChunkBytes)
        var lineBuffer = Data()
        var droppingOversizedLine = false
        var totalBytesRead = 0

        while totalBytesRead < maxConnectionBytes && Date() < deadline {
            let bytesRead = chunk.withUnsafeMutableBytes { rawBuffer -> Int in
                guard let base = rawBuffer.baseAddress else { return 0 }
                return read(fd, base, rawBuffer.count)
            }

            if bytesRead > 0 {
                totalBytesRead += bytesRead
                var sliceStart = 0

                while sliceStart < bytesRead {
                    var newlineIndex: Int?
                    for index in sliceStart..<bytesRead where chunk[index] == 0x0A {
                        newlineIndex = index
                        break
                    }

                    let segmentEnd = newlineIndex ?? bytesRead
                    let segmentCount = segmentEnd - sliceStart

                    if !droppingOversizedLine && segmentCount > 0 {
                        if lineBuffer.count + segmentCount > SocketProtocol.maxFrameBytes {
                            droppingOversizedLine = true
                            lineBuffer.removeAll(keepingCapacity: false)
                        } else {
                            lineBuffer.append(contentsOf: chunk[sliceStart..<segmentEnd])
                        }
                    }

                    if let newlineIndex {
                        if !droppingOversizedLine && !lineBuffer.isEmpty,
                           let event = SocketProtocol.decode(lineBuffer) {
                            onEvent(event)
                        }
                        lineBuffer.removeAll(keepingCapacity: false)
                        droppingOversizedLine = false
                        sliceStart = newlineIndex + 1
                    } else {
                        break
                    }
                }
            } else if bytesRead == 0 {
                break
            } else {
                let err = errno
                if err == EINTR {
                    continue
                }
                break
            }
        }

        if !droppingOversizedLine && !lineBuffer.isEmpty,
           let event = SocketProtocol.decode(lineBuffer) {
            onEvent(event)
        }
    }

    // MARK: - POSIX Helpers

    private static func unlinkStaleSocketIfSafe(at path: String) -> Bool {
        var st = stat()
        if lstat(path, &st) == 0 {
            guard (st.st_mode & S_IFMT) == S_IFSOCK else {
                return false
            }
            return unlink(path) == 0
        }
        return errno == ENOENT
    }

    private static func configureNoSigPipe(_ fd: Int32) {
        #if canImport(Darwin)
        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        #endif
    }

    private static func setCloseOnExec(_ fd: Int32) {
        let flags = fcntl(fd, F_GETFD, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFD, flags | FD_CLOEXEC)
        }
    }

    private static func setNonBlocking(_ fd: Int32) -> Bool {
        let flags = fcntl(fd, F_GETFL, 0)
        guard flags >= 0 else { return false }
        return fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0
    }

    private static func setReceiveTimeout(_ fd: Int32, seconds: Int) {
        var tv = timeval(tv_sec: seconds, tv_usec: 0)
        _ = withUnsafePointer(to: &tv) { ptr in
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, ptr, socklen_t(MemoryLayout<timeval>.size))
        }
    }
}
