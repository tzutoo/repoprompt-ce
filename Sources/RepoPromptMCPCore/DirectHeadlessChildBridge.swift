#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif
import Foundation
import RepoPromptDomainRuntime
import RepoPromptPlatform

package enum DirectHeadlessChildBridge {
    private enum PumpDirection {
        case upstream
        case downstream
    }

    enum BridgeError: Error {
        case incompleteCarrier
        case untrustedEndpoint
        case socket(errno: Int32)
        case pathTooLong
        case connect(errno: Int32)
        case read(errno: Int32)
        case write(errno: Int32)
        case writeTimeout
    }

    package static func isRequested(environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        environment[DomainChildLaunchCarrier.endpointEnvironmentKey] != nil
            || environment[DomainChildLaunchCarrier.launchTokenEnvironmentKey] != nil
    }

    package static func run(environment: [String: String] = ProcessInfo.processInfo.environment) async throws {
        guard let endpoint = environment[DomainChildLaunchCarrier.endpointEnvironmentKey],
              let launchToken = environment[DomainChildLaunchCarrier.launchTokenEnvironmentKey],
              let principal = environment[DomainChildLaunchCarrier.clientPrincipalEnvironmentKey],
              let provider = environment[DomainChildLaunchCarrier.providerIdentifierEnvironmentKey],
              let rawRunID = environment[DomainChildLaunchCarrier.runIDEnvironmentKey],
              let runID = UUID(uuidString: rawRunID)
        else {
            throw BridgeError.incompleteCarrier
        }
        let handshake = DirectHeadlessChildEndpoint.Handshake(
            launchToken: launchToken,
            clientPrincipal: principal,
            providerIdentifier: provider,
            runID: runID,
            launchID: environment[DomainChildLaunchCarrier.launchIDEnvironmentKey].flatMap(UUID.init(uuidString:)),
            oracleGroupID: environment[DomainChildLaunchCarrier.oracleGroupIDEnvironmentKey]
                .flatMap(UUID.init(uuidString:))
                .map(OracleGroupID.init(rawValue:)),
            oracleLaneID: environment[DomainChildLaunchCarrier.oracleLaneIDEnvironmentKey]
                .flatMap(Int.init)
                .flatMap { try? OracleLaneID(index: $0) },
            oracleGroupClaimID: environment[DomainChildLaunchCarrier.oracleGroupClaimIDEnvironmentKey]
                .flatMap(UUID.init(uuidString:))
        )

        #if os(Windows)
            guard endpoint.hasPrefix(#"\\.\pipe\"#) else {
                throw BridgeError.untrustedEndpoint
            }
            let stream: any PlatformIPCStream
            do {
                stream = try PlatformIPCClient.connect(to: .windowsNamedPipe(endpoint))
            } catch let PlatformIPCError.connectFailed(_, code) {
                throw BridgeError.connect(errno: code)
            }
            defer { stream.shutdownAndClose() }
            try await bridge(
                stream: stream,
                input: .standardInput,
                output: .standardOutput,
                handshake: handshake
            )
        #else
            try validatePrivateEndpoint(path: endpoint)
            let fd = try connect(path: endpoint)
            defer { PlatformPOSIX.close(fd) }
            var bytes = try JSONEncoder().encode(handshake)
            bytes.append(0x0A)
            try writeAll(bytes, to: fd)

            try await withThrowingTaskGroup(of: PumpDirection.self) { group in
                group.addTask {
                    try pump(from: STDIN_FILENO, to: fd)
                    return .upstream
                }
                group.addTask {
                    try pump(from: fd, to: STDOUT_FILENO)
                    return .downstream
                }
                while let completed = try await group.next() {
                    switch completed {
                    case .upstream:
                        // EOF from the nested client's stdin only closes the request half. Keep the
                        // response pump alive until the private endpoint reaches its terminal boundary.
                        PlatformPOSIX.shutdown(fd, Int32(SHUT_WR))
                    case .downstream:
                        PlatformPOSIX.shutdown(fd, Int32(SHUT_RDWR))
                        group.cancelAll()
                        return
                    }
                }
            }
        #endif
    }

    /// Cross-platform duplex bridge over `PlatformIPCStream` (used natively on Windows named pipes
    /// and available for cross-OS stream bridging tests on POSIX).
    package static func bridge(
        stream: any PlatformIPCStream,
        input: FileHandle,
        output: FileHandle,
        handshake: DirectHeadlessChildEndpoint.Handshake
    ) async throws {
        var handshakeBytes = try JSONEncoder().encode(handshake)
        handshakeBytes.append(0x0A)
        try await stream.writeAll(handshakeBytes)

        try await withThrowingTaskGroup(of: PumpDirection.self) { group in
            group.addTask {
                while !Task.isCancelled {
                    let chunk = try await Self.readNextChunk(from: input, maxBytes: 16 * 1024)
                    if chunk.isEmpty {
                        return .upstream
                    }
                    try await stream.writeAll(chunk)
                }
                return .upstream
            }
            group.addTask {
                while !Task.isCancelled {
                    let chunk: Data
                    do {
                        chunk = try await stream.readChunk(maxBytes: 16 * 1024)
                    } catch PlatformIPCError.closed {
                        return .downstream
                    }
                    if chunk.isEmpty {
                        return .downstream
                    }
                    try output.write(contentsOf: chunk)
                }
                return .downstream
            }
            while let completed = try await group.next() {
                switch completed {
                case .upstream:
                    // Keep downstream alive until endpoint closes.
                    continue
                case .downstream:
                    stream.shutdownAndClose()
                    group.cancelAll()
                    return
                }
            }
        }
    }

    private static func readNextChunk(from handle: FileHandle, maxBytes: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let data = try handle.read(upToCount: maxBytes) ?? Data()
                    continuation.resume(returning: data)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    #if !os(Windows)
        private static func validatePrivateEndpoint(path: String) throws {
            var socketInfo = stat()
            guard lstat(path, &socketInfo) == 0,
                  socketInfo.st_uid == geteuid(),
                  (socketInfo.st_mode & S_IFMT) == S_IFSOCK,
                  (socketInfo.st_mode & 0o077) == 0
            else {
                throw BridgeError.untrustedEndpoint
            }
            var parentInfo = stat()
            let parent = URL(fileURLWithPath: path).deletingLastPathComponent().path
            guard lstat(parent, &parentInfo) == 0,
                  parentInfo.st_uid == geteuid(),
                  (parentInfo.st_mode & S_IFMT) == S_IFDIR,
                  (parentInfo.st_mode & 0o077) == 0
            else {
                throw BridgeError.untrustedEndpoint
            }
        }

        private static func connect(path: String) throws -> Int32 {
            let fd = PlatformPOSIX.socket(AF_UNIX, PlatformPOSIX.sockStream, 0)
            guard fd >= 0 else { throw BridgeError.socket(errno: errno) }
            PlatformPOSIX.disableSigPipe(fd)
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            let bytes = path.utf8CString
            guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
                PlatformPOSIX.close(fd)
                throw BridgeError.pathTooLong
            }
            withUnsafeMutablePointer(to: &address.sun_path) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: bytes.count) { destination in
                    for (index, byte) in bytes.enumerated() {
                        destination[index] = byte
                    }
                }
            }
            let result = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    PlatformPOSIX.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard result == 0 else {
                let code = errno
                PlatformPOSIX.close(fd)
                throw BridgeError.connect(errno: code)
            }
            return fd
        }

        private static func pump(from source: Int32, to destination: Int32) throws {
            var buffer = [UInt8](repeating: 0, count: 16 * 1024)
            while !Task.isCancelled {
                var descriptor = pollfd(fd: source, events: Int16(POLLIN | POLLERR | POLLHUP), revents: 0)
                let polled = PlatformPOSIX.poll(&descriptor, 1, 100)
                if polled == 0 { continue }
                if polled < 0 {
                    if errno == EINTR { continue }
                    throw BridgeError.read(errno: errno)
                }
                let count = PlatformPOSIX.read(source, &buffer, buffer.count)
                if count == 0 { return }
                if count < 0 {
                    if errno == EINTR || errno == EAGAIN { continue }
                    throw BridgeError.read(errno: errno)
                }
                try buffer.withUnsafeBytes { raw in
                    try writeAll(Data(raw.prefix(count)), to: destination)
                }
            }
        }

        static func writeAll(
            _ data: Data,
            to fd: Int32,
            stallTimeout: TimeInterval = 5
        ) throws {
            do {
                try NonBlockingFDWriter.writeAll(
                    data,
                    to: fd,
                    stallTimeout: stallTimeout
                )
            } catch let error as NonBlockingFDWriteError {
                switch error {
                case .cancelled:
                    throw CancellationError()
                case .localTimeout:
                    throw BridgeError.writeTimeout
                case .brokenPipe:
                    throw BridgeError.write(errno: EPIPE)
                case let .fcntlFailed(errorNumber),
                     let .pollFailed(errorNumber):
                    throw BridgeError.write(errno: errorNumber)
                case let .writeFailed(errorNumber, _, _):
                    throw BridgeError.write(errno: errorNumber)
                }
            }
        }
    #endif
}
