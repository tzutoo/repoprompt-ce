import Dispatch
import Foundation
import RepoPromptC

extension PlatformPeerCredentials {
    init(raw: rpce_ipc_peer_info_t) {
        var sidCopy = raw.user_sid
        let sidString: String? = withUnsafeBytes(of: &sidCopy) { buffer in
            let bytes = buffer.prefix { $0 != 0 }
            guard !bytes.isEmpty else { return nil }
            return String(decoding: bytes, as: UTF8.self)
        }
        self.init(
            pid: raw.has_pid ? raw.pid : nil,
            uid: raw.has_uid ? raw.uid : nil,
            userSID: sidString
        )
    }
}

public extension PlatformIPCEndpoint {
    var nativeAddress: String {
        switch self {
        case let .unixSocket(url):
            PlatformPath.fileSystemPath(from: url)
        case let .windowsNamedPipe(name):
            name.hasPrefix(#"\\.\pipe\"#) ? name : #"\\.\pipe\"# + name
        }
    }

    static func defaultDaemonEndpoint(
        isDebug: Bool,
        profile: String? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> PlatformIPCEndpoint {
        let sanitizedProfile = profile?.trimmingCharacters(in: .whitespacesAndNewlines)
        let profileSuffix = (sanitizedProfile?.isEmpty == false) ? "-\(sanitizedProfile!)" : ""
        #if os(Windows)
            let flavor = isDebug ? "debug" : "release"
            return .windowsNamedPipe("repoprompt-ce-daemon-\(flavor)\(profileSuffix)")
        #else
            let dirs = PlatformProfileDirectories.resolve(isDebug: isDebug, environment: environment)
            let fileName = "daemon\(profileSuffix).sock"
            return .unixSocket(dirs.stateRoot.appendingPathComponent(fileName, isDirectory: false))
        #endif
    }
}

public enum PlatformIPCError: Error, Equatable, Sendable {
    case addressInUse(String)
    case listenFailed(endpoint: String, code: Int32)
    case connectFailed(endpoint: String, code: Int32)
    case readFailed(code: Int32)
    case writeFailed(code: Int32)
    case closed
}

public final class NativePlatformIPCStream: PlatformIPCStream, @unchecked Sendable {
    public let peerCredentials: PlatformPeerCredentials

    private let lock = NSLock()
    private var handle: rpce_ipc_handle_t
    private var isClosed = false
    private var inFlightIO = 0
    private let readQueue = DispatchQueue(label: "com.repoprompt.ce.platform.ipc.stream.read", qos: .userInitiated)
    private let writeQueue = DispatchQueue(label: "com.repoprompt.ce.platform.ipc.stream.write", qos: .userInitiated)

    init(handle: rpce_ipc_handle_t, peerCredentials: PlatformPeerCredentials) {
        self.handle = handle
        self.peerCredentials = peerCredentials
    }

    deinit {
        shutdownAndClose()
    }

    private func isStreamClosed() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isClosed
    }

    private func acquireHandleForIO() -> rpce_ipc_handle_t? {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed, handle.raw != -1 else { return nil }
        inFlightIO += 1
        return handle
    }

    private func releaseHandleAfterIO() {
        var handleToClose = rpce_ipc_handle_t(raw: -1)
        lock.lock()
        inFlightIO -= 1
        if isClosed, inFlightIO == 0, handle.raw != -1 {
            handleToClose = handle
            handle = rpce_ipc_handle_t(raw: -1)
        }
        lock.unlock()
        if handleToClose.raw != -1 {
            rpce_ipc_close(handleToClose)
        }
    }

    public func readChunk(maxBytes: Int = 65536) async throws -> Data {
        if isStreamClosed() {
            throw PlatformIPCError.closed
        }
        let count = max(1, maxBytes)
        return try await withCheckedThrowingContinuation { continuation in
            readQueue.async {
                guard let rawHandle = self.acquireHandleForIO() else {
                    continuation.resume(throwing: PlatformIPCError.closed)
                    return
                }
                defer { self.releaseHandleAfterIO() }

                var buffer = [UInt8](repeating: 0, count: count)
                var err: Int32 = 0
                let readCount = buffer.withUnsafeMutableBytes { rawBuf in
                    rpce_ipc_read(rawHandle, rawBuf.baseAddress, count, &err)
                }
                if readCount > 0 {
                    continuation.resume(returning: Data(buffer.prefix(Int(readCount))))
                } else if readCount == 0 {
                    continuation.resume(returning: Data())
                } else if self.isStreamClosed() {
                    continuation.resume(throwing: PlatformIPCError.closed)
                } else {
                    continuation.resume(throwing: PlatformIPCError.readFailed(code: err))
                }
            }
        }
    }

    public func writeAll(_ data: Data) async throws {
        guard !data.isEmpty else { return }
        if isStreamClosed() {
            throw PlatformIPCError.closed
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            writeQueue.async {
                guard let rawHandle = self.acquireHandleForIO() else {
                    continuation.resume(throwing: PlatformIPCError.closed)
                    return
                }
                defer { self.releaseHandleAfterIO() }

                let rc: Int32 = data.withUnsafeBytes { rawBuf in
                    rpce_ipc_write_all(rawHandle, rawBuf.baseAddress, rawBuf.count)
                }
                if rc == 0 {
                    continuation.resume()
                } else if self.isStreamClosed() {
                    continuation.resume(throwing: PlatformIPCError.closed)
                } else {
                    continuation.resume(throwing: PlatformIPCError.writeFailed(code: rc))
                }
            }
        }
    }

    public func shutdownAndClose() {
        var handleToShutdown = rpce_ipc_handle_t(raw: -1)
        var handleToClose = rpce_ipc_handle_t(raw: -1)
        lock.lock()
        if isClosed {
            lock.unlock()
            return
        }
        isClosed = true
        if handle.raw != -1 {
            handleToShutdown = handle
            if inFlightIO == 0 {
                handleToClose = handle
                handle = rpce_ipc_handle_t(raw: -1)
            } else {
                // Pin descriptor so rpce_ipc_shutdown cannot race with an in-flight worker releasing the last ref.
                inFlightIO += 1
            }
        }
        lock.unlock()

        if handleToClose.raw != -1 {
            rpce_ipc_shutdown(handleToShutdown)
            rpce_ipc_close(handleToClose)
        } else if handleToShutdown.raw != -1 {
            rpce_ipc_shutdown(handleToShutdown)
            releaseHandleAfterIO()
        }
    }
}

public enum PlatformIPCClient {
    public static func connect(
        to endpoint: PlatformIPCEndpoint,
        timeoutMilliseconds: UInt32 = 2000
    ) throws -> any PlatformIPCStream {
        let address = endpoint.nativeAddress
        var clientHandle = rpce_ipc_handle_t(raw: -1)
        let rc = address.withCString { cAddress in
            rpce_ipc_connect(cAddress, timeoutMilliseconds, &clientHandle)
        }
        guard rc == 0 else {
            throw PlatformIPCError.connectFailed(endpoint: address, code: rc)
        }
        return NativePlatformIPCStream(handle: clientHandle, peerCredentials: PlatformPeerCredentials(pid: nil))
    }
}

public final class NativePlatformIPCServer: PlatformIPCServer, @unchecked Sendable {
    public let endpoint: PlatformIPCEndpoint
    public let backlog: Int32

    public var endpointDisplay: String {
        endpoint.displayString
    }

    private let lock = NSLock()
    private var serverHandle = rpce_ipc_handle_t(raw: -1)
    private var stopWaitHandle = rpce_ipc_handle_t(raw: -1)
    private var stopTriggerHandle = rpce_ipc_handle_t(raw: -1)
    private var isRunning = false
    private var acceptQueue: DispatchQueue?
    private let stoppedSemaphore = DispatchSemaphore(value: 1)

    public init(endpoint: PlatformIPCEndpoint, backlog: Int32 = 64) {
        self.endpoint = endpoint
        self.backlog = backlog
    }

    deinit {
        stopSync()
    }

    public func start(
        onConnection: @escaping @Sendable (any PlatformIPCStream) async -> Void
    ) throws {
        lock.lock()
        defer { lock.unlock() }
        guard !isRunning else { return }

        if case let .unixSocket(url) = endpoint {
            let parent = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: parent,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }

        let address = endpoint.nativeAddress
        var listenHandle = rpce_ipc_handle_t(raw: -1)
        let listenRC = address.withCString { cAddress in
            rpce_ipc_listen(cAddress, backlog, &listenHandle)
        }
        guard listenRC == 0 else {
            #if !os(Windows)
                if listenRC == EADDRINUSE {
                    throw PlatformIPCError.addressInUse(address)
                }
            #else
                // 100 is the ucrt EADDRINUSE value the C shim returns for an
                // existing pipe name; 48/10048 are the BSD/Winsock values.
                if listenRC == 48 || listenRC == 100 || listenRC == 10048 {
                    throw PlatformIPCError.addressInUse(address)
                }
            #endif
            throw PlatformIPCError.listenFailed(endpoint: address, code: listenRC)
        }

        var waitHandle = rpce_ipc_handle_t(raw: -1)
        var triggerHandle = rpce_ipc_handle_t(raw: -1)
        let stopRC = rpce_ipc_stop_signal_create(&waitHandle, &triggerHandle)
        guard stopRC == 0 else {
            rpce_ipc_close(listenHandle)
            throw PlatformIPCError.listenFailed(endpoint: address, code: stopRC)
        }

        serverHandle = listenHandle
        stopWaitHandle = waitHandle
        stopTriggerHandle = triggerHandle
        isRunning = true

        let initialServerHandle = listenHandle
        let waitHandleSnapshot = waitHandle
        let queue = DispatchQueue(label: "com.repoprompt.ce.platform.ipc.accept", qos: .userInitiated)
        acceptQueue = queue
        stoppedSemaphore.wait()

        queue.async { [weak self] in
            defer { self?.stoppedSemaphore.signal() }
            guard let self else { return }
            var currentServer = initialServerHandle
            while true {
                var clientHandle = rpce_ipc_handle_t(raw: -1)
                var rawPeer = rpce_ipc_peer_info_t()
                let rc = address.withCString { cAddress in
                    rpce_ipc_accept(&currentServer, cAddress, waitHandleSnapshot, &clientHandle, &rawPeer)
                }
                lock.lock()
                serverHandle = currentServer
                let stillRunning = isRunning
                lock.unlock()

                if rc == 0 {
                    let stream = NativePlatformIPCStream(
                        handle: clientHandle,
                        peerCredentials: PlatformPeerCredentials(raw: rawPeer)
                    )
                    Task.detached(priority: .userInitiated) {
                        await onConnection(stream)
                    }
                    continue
                }
                if rc == 1 || !stillRunning {
                    break
                }
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
    }

    public func stop() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                stopSync()
                continuation.resume()
            }
        }
    }

    public func stopSync() {
        lock.lock()
        guard isRunning else {
            lock.unlock()
            return
        }
        isRunning = false
        let trigger = stopTriggerHandle
        let wait = stopWaitHandle
        lock.unlock()

        rpce_ipc_stop_signal_trigger(trigger)
        stoppedSemaphore.wait()
        stoppedSemaphore.signal()

        lock.lock()
        let handleToClose = serverHandle
        serverHandle = rpce_ipc_handle_t(raw: -1)
        stopWaitHandle = rpce_ipc_handle_t(raw: -1)
        stopTriggerHandle = rpce_ipc_handle_t(raw: -1)
        acceptQueue = nil
        lock.unlock()

        rpce_ipc_close(handleToClose)
        rpce_ipc_stop_signal_close(wait, trigger)

        if case let .unixSocket(url) = endpoint {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

public enum PlatformDaemonShutdownSignal {
    public static func install() {
        rpce_daemon_shutdown_signal_install()
    }

    public static var isRequested: Bool {
        rpce_daemon_shutdown_signal_requested()
    }

    public static func reset() {
        rpce_daemon_shutdown_signal_reset()
    }

    public static func restore() {
        rpce_daemon_shutdown_signal_restore()
    }

    public static func waitUntilRequested(pollInterval: Duration = .milliseconds(50)) async {
        while !Task.isCancelled, !isRequested {
            try? await Task.sleep(for: pollInterval)
        }
    }
}
