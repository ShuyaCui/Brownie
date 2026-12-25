import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public enum SocketProtocol {
    public static let maxFrameBytes = 65_536

    public static var defaultSocketDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".brownie")
    }

    public static var defaultSocketPath: String {
        defaultSocketDirectoryURL.appendingPathComponent("b.sock").path
    }

    public static func ensureSocketDirectory(at directoryURL: URL = defaultSocketDirectoryURL) throws {
        let fm = FileManager.default
        try fm.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        if chmod(directoryURL.path, 0o700) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EACCES)
        }
    }

    public static func validateSunPath(_ path: String) -> Bool {
        let utf8 = Array(path.utf8)
        let maxBytes = MemoryLayout.size(ofValue: sockaddr_un().sun_path)
        return !utf8.isEmpty && utf8.count < maxBytes && !utf8.contains(0)
    }

    public static func encode(_ event: HookEvent) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard var data = try? encoder.encode(event) else {
            return nil
        }
        data.append(0x0A)
        guard data.count <= maxFrameBytes else {
            return nil
        }
        return data
    }

    public static func decode(_ line: Data) -> HookEvent? {
        guard !line.isEmpty, line.count <= maxFrameBytes else {
            return nil
        }
        var end = line.endIndex
        while end > line.startIndex {
            let byte = line[line.index(before: end)]
            if byte == 0x0A || byte == 0x0D {
                end = line.index(before: end)
            } else {
                break
            }
        }
        guard end > line.startIndex else {
            return nil
        }
        let payload = line[line.startIndex..<end]
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(HookEvent.self, from: Data(payload))
    }
}

public enum SocketClient {
    public static func send(
        event: HookEvent,
        socketPath: String = SocketProtocol.defaultSocketPath,
        timeoutMs: Int32 = 80
    ) -> Bool {
        guard SocketProtocol.validateSunPath(socketPath),
              let payload = SocketProtocol.encode(event) else {
            return false
        }

        let effectiveTimeoutMs = max(1, timeoutMs)
        let deadlineMs = monotonicNowMs() + Int64(effectiveTimeoutMs)

        #if canImport(Glibc)
        let streamType = Int32(SOCK_STREAM.rawValue)
        #else
        let streamType = SOCK_STREAM
        #endif
        let fd = socket(AF_UNIX, streamType, 0)
        guard fd >= 0 else {
            return false
        }
        defer {
            _ = close(fd)
        }

        #if canImport(Darwin)
        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        #endif

        let flags = fcntl(fd, F_GETFL, 0)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else {
            return false
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let utf8 = Array(socketPath.utf8)
        #if canImport(Darwin)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        #endif
        withUnsafeMutableBytes(of: &addr.sun_path) { rawBuffer in
            rawBuffer.copyBytes(from: utf8)
            rawBuffer[utf8.count] = 0
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let connectResult = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                connect(fd, sockPtr, addrLen)
            }
        }

        if connectResult != 0 {
            let connectErr = errno
            guard connectErr == EINPROGRESS || connectErr == EAGAIN else {
                return false
            }
            guard waitWritable(fd: fd, deadlineMs: deadlineMs) else {
                return false
            }
            var socketError: Int32 = 0
            var socketErrorLen = socklen_t(MemoryLayout<Int32>.size)
            guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &socketError, &socketErrorLen) == 0,
                  socketError == 0 else {
                return false
            }
        }

        let sendFlags: Int32
        #if canImport(Darwin)
        sendFlags = 0
        #else
        sendFlags = Int32(MSG_NOSIGNAL)
        #endif

        return payload.withUnsafeBytes { rawBuffer -> Bool in
            guard let base = rawBuffer.baseAddress else { return false }
            var offset = 0
            let total = rawBuffer.count

            while offset < total {
                if remainingMs(until: deadlineMs) <= 0 {
                    return false
                }
                let sent = posixSend(fd: fd, buffer: base.advanced(by: offset), length: total - offset, flags: sendFlags)
                if sent > 0 {
                    offset += sent
                } else if sent == 0 {
                    return false
                } else {
                    let err = errno
                    if err == EINTR {
                        continue
                    }
                    if err == EAGAIN || err == EWOULDBLOCK {
                        guard waitWritable(fd: fd, deadlineMs: deadlineMs) else {
                            return false
                        }
                        continue
                    }
                    return false
                }
            }
            return true
        }
    }

    private static func posixSend(fd: Int32, buffer: UnsafeRawPointer, length: Int, flags: Int32) -> Int {
        #if canImport(Darwin)
        return Darwin.send(fd, buffer, length, flags)
        #elseif canImport(Glibc)
        return Glibc.send(fd, buffer, length, flags)
        #else
        return -1
        #endif
    }

    private static func waitWritable(fd: Int32, deadlineMs: Int64) -> Bool {
        while true {
            let remaining = remainingMs(until: deadlineMs)
            guard remaining > 0 else {
                return false
            }
            var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            let result = poll(&pfd, 1, remaining)
            if result > 0 {
                return (pfd.revents & Int16(POLLNVAL | POLLERR)) == 0
            }
            if result == 0 {
                return false
            }
            if errno != EINTR {
                return false
            }
        }
    }

    private static func monotonicNowMs() -> Int64 {
        var ts = timespec()
        guard clock_gettime(CLOCK_MONOTONIC, &ts) == 0 else {
            return 0
        }
        return Int64(ts.tv_sec) * 1_000 + Int64(ts.tv_nsec) / 1_000_000
    }

    private static func remainingMs(until deadlineMs: Int64) -> Int32 {
        let diff = deadlineMs - monotonicNowMs()
        if diff <= 0 {
            return 0
        }
        return Int32(min(diff, Int64(Int32.max)))
    }
}
