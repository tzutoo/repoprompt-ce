#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif
import Foundation
import Logging
import MCP
import RepoPromptC
import RepoPromptDomainRuntime
import RepoPromptPlatform

package actor DirectHeadlessChildEndpoint {
    package struct Handshake: Codable {
        package let launchToken: String
        package let clientPrincipal: String
        package let providerIdentifier: String
        package let runID: UUID
        package let launchID: UUID?
        package let oracleGroupID: OracleGroupID?
        package let oracleLaneID: OracleLaneID?
        package let oracleGroupClaimID: UUID?

        package init(
            launchToken: String,
            clientPrincipal: String,
            providerIdentifier: String,
            runID: UUID,
            launchID: UUID? = nil,
            oracleGroupID: OracleGroupID? = nil,
            oracleLaneID: OracleLaneID? = nil,
            oracleGroupClaimID: UUID? = nil
        ) {
            self.launchToken = launchToken
            self.clientPrincipal = clientPrincipal
            self.providerIdentifier = providerIdentifier
            self.runID = runID
            self.launchID = launchID
            self.oracleGroupID = oracleGroupID
            self.oracleLaneID = oracleLaneID
            self.oracleGroupClaimID = oracleGroupClaimID
        }
    }

    enum EndpointError: Error, Equatable {
        case pathTooLong
        case socket(errno: Int32)
        case bind(errno: Int32)
        case listen(errno: Int32)
        case handshakeTimeout
        case handshakeTooLarge
        case handshakeRead(errno: Int32)
        case invalidHandshake
    }

    typealias ClientHandler = @Sendable (
        _ fd: Int32,
        _ observedPeerPID: Int32?,
        _ handshake: Handshake
    ) async -> Void

    package typealias StreamClientHandler = @Sendable (
        _ stream: any PlatformIPCStream,
        _ observedPeerPID: Int32?,
        _ handshake: Handshake
    ) async -> Void

    private struct ClientTask {
        let fd: Int32
        let task: Task<Void, Never>
    }

    #if !os(Windows)
        private struct SocketIdentity: Equatable {
            let device: dev_t
            let inode: ino_t
        }
    #endif

    nonisolated let socketURL: URL
    package nonisolated var endpointDescriptor: String {
        #if os(Windows)
            #"\\.\pipe\repoprompt-ce-child-\#(endpointID)"#
        #else
            socketURL.path
        #endif
    }

    private let endpointID: String
    private let directoryURL: URL
    private let logger: Logger
    private var listenFD: Int32 = -1
    #if !os(Windows)
        private var socketIdentity: SocketIdentity?
        private var directoryIdentity: SocketIdentity?
    #endif
    private var platformServer: NativePlatformIPCServer?
    private var acceptTask: Task<Void, Never>?
    private var clientTasks: [UUID: ClientTask] = [:]

    init(directory: URL, logger: Logger) {
        let id = String(UUID().uuidString.prefix(12))
        endpointID = id
        directoryURL = directory
        socketURL = directory.appendingPathComponent("c-\(id).sock", isDirectory: false)
        self.logger = logger
    }

    #if !os(Windows)
        func start(handler: @escaping ClientHandler) throws {
            guard listenFD < 0 else { return }
            let directory = socketURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            directoryIdentity = Self.identity(at: directory.path)

            let fd = PlatformPOSIX.socket(AF_UNIX, PlatformPOSIX.sockStream, 0)
            guard fd >= 0 else { throw EndpointError.socket(errno: errno) }
            PlatformPOSIX.disableSigPipe(fd)
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            let bytes = socketURL.path.utf8CString
            guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
                PlatformPOSIX.close(fd)
                throw EndpointError.pathTooLong
            }
            withUnsafeMutablePointer(to: &address.sun_path) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: bytes.count) { destination in
                    for (index, byte) in bytes.enumerated() {
                        destination[index] = byte
                    }
                }
            }
            let bindResult = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    PlatformPOSIX.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard bindResult == 0 else {
                let code = errno
                PlatformPOSIX.close(fd)
                throw EndpointError.bind(errno: code)
            }
            guard chmod(socketURL.path, 0o600) == 0 else {
                let code = errno
                PlatformPOSIX.close(fd)
                unlink(socketURL.path)
                throw EndpointError.bind(errno: code)
            }
            guard PlatformPOSIX.listen(fd, 8) == 0 else {
                let code = errno
                PlatformPOSIX.close(fd)
                unlink(socketURL.path)
                throw EndpointError.listen(errno: code)
            }
            listenFD = fd
            socketIdentity = Self.identity(at: socketURL.path)
            acceptTask = Task.detached(priority: .userInitiated) { [weak self] in
                guard let self else { return }
                await Self.acceptLoop(endpoint: self, fd: fd, handler: handler)
            }
        }
    #endif

    /// Cross-platform `PlatformIPCServer`-backed listener (used on Windows named pipes and
    /// cross-OS daemon child endpoints).
    package func startPlatformStream(handler: @escaping StreamClientHandler) throws {
        guard platformServer == nil else { return }
        #if os(Windows)
            let ipcEndpoint = PlatformIPCEndpoint.windowsNamedPipe(endpointDescriptor)
        #else
            let ipcEndpoint = PlatformIPCEndpoint.unixSocket(socketURL)
        #endif
        let server = NativePlatformIPCServer(endpoint: ipcEndpoint, backlog: 8)
        let logger = logger
        try server.start { stream in
            defer { stream.shutdownAndClose() }
            do {
                let handshake = try await Self.readHandshake(from: stream)
                await handler(stream, stream.peerCredentials.pid, handshake)
            } catch {
                logger.warning("Rejected private child stream connection", metadata: ["error": "\(error)"])
            }
        }
        platformServer = server
    }

    func stop() async {
        if let server = platformServer {
            platformServer = nil
            await server.stop()
        }
        #if !os(Windows)
            let listener = listenFD
            listenFD = -1
            if listener >= 0 {
                PlatformPOSIX.shutdown(listener, Int32(SHUT_RDWR))
                PlatformPOSIX.close(listener)
            }
            acceptTask?.cancel()
            let accept = acceptTask
            acceptTask = nil
            let clients = Array(clientTasks.values)
            clientTasks.removeAll()
            for client in clients {
                PlatformPOSIX.shutdown(client.fd, Int32(SHUT_RDWR))
                client.task.cancel()
            }
            await accept?.value
            for client in clients {
                await client.task.value
            }
            if socketIdentity == Self.identity(at: socketURL.path) {
                unlink(socketURL.path)
            }
            socketIdentity = nil
            if directoryIdentity == Self.identity(at: directoryURL.path),
               (try? FileManager.default.contentsOfDirectory(atPath: directoryURL.path).isEmpty) == true
            {
                try? FileManager.default.removeItem(at: directoryURL)
            }
            directoryIdentity = nil
        #endif
    }

    package nonisolated static func readHandshake(
        from stream: any PlatformIPCStream,
        timeout: Duration = .seconds(5)
    ) async throws -> Handshake {
        let deadline = ContinuousClock.now + timeout
        var buffer = Data()
        while ContinuousClock.now < deadline {
            let chunk: Data
            do {
                chunk = try await stream.readChunk(maxBytes: 1)
            } catch PlatformIPCError.closed {
                throw EndpointError.invalidHandshake
            }
            if chunk.isEmpty {
                throw EndpointError.invalidHandshake
            }
            for byte in chunk {
                if byte == 0x0A {
                    guard let handshake = try? JSONDecoder().decode(Handshake.self, from: buffer) else {
                        throw EndpointError.invalidHandshake
                    }
                    return handshake
                }
                buffer.append(byte)
                if buffer.count > 16 * 1024 {
                    throw EndpointError.handshakeTooLarge
                }
            }
        }
        throw EndpointError.handshakeTimeout
    }

    #if !os(Windows)
        private nonisolated static func acceptLoop(
            endpoint: DirectHeadlessChildEndpoint,
            fd: Int32,
            handler: @escaping ClientHandler
        ) async {
            while !Task.isCancelled {
                var descriptor = pollfd(fd: fd, events: Int16(POLLIN | POLLERR | POLLHUP), revents: 0)
                let polled = PlatformPOSIX.poll(&descriptor, 1, 100)
                if polled == 0 { continue }
                if polled < 0 {
                    if errno == EINTR { continue }
                    return
                }
                let clientFD = rpce_accept_cloexec(fd)
                if clientFD < 0 {
                    if errno == EINTR || errno == EAGAIN { continue }
                    return
                }
                PlatformPOSIX.disableSigPipe(clientFD)
                await endpoint.acceptClient(fd: clientFD, handler: handler)
            }
        }

        private func acceptClient(fd: Int32, handler: @escaping ClientHandler) {
            let id = UUID()
            let logger = logger
            let task = Task.detached(priority: .userInitiated) { [weak self] in
                defer { PlatformPOSIX.close(fd) }
                do {
                    let handshake = try Self.readHandshake(fd: fd)
                    let peerPID = Self.peerPID(fd: fd)
                    await handler(fd, peerPID, handshake)
                } catch {
                    logger.warning("Rejected private child endpoint connection", metadata: ["error": "\(error)"])
                }
                await self?.clientFinished(id)
            }
            clientTasks[id] = ClientTask(fd: fd, task: task)
        }

        private func clientFinished(_ id: UUID) {
            clientTasks.removeValue(forKey: id)
        }

        private nonisolated static func readHandshake(fd: Int32) throws -> Handshake {
            let deadline = ContinuousClock().now.advanced(by: .seconds(5))
            var bytes: [UInt8] = []
            var byte: UInt8 = 0
            while ContinuousClock().now < deadline {
                var descriptor = pollfd(fd: fd, events: Int16(POLLIN | POLLERR | POLLHUP), revents: 0)
                let polled = PlatformPOSIX.poll(&descriptor, 1, 100)
                if polled == 0 { continue }
                if polled < 0 {
                    if errno == EINTR { continue }
                    throw EndpointError.handshakeRead(errno: errno)
                }
                let count = PlatformPOSIX.read(fd, &byte, 1)
                if count == 0 { throw EndpointError.invalidHandshake }
                if count < 0 {
                    if errno == EINTR || errno == EAGAIN { continue }
                    throw EndpointError.handshakeRead(errno: errno)
                }
                if byte == 0x0A {
                    guard let handshake = try? JSONDecoder().decode(Handshake.self, from: Data(bytes)) else {
                        throw EndpointError.invalidHandshake
                    }
                    return handshake
                }
                bytes.append(byte)
                if bytes.count > 16 * 1024 { throw EndpointError.handshakeTooLarge }
            }
            throw EndpointError.handshakeTimeout
        }

        private nonisolated static func peerPID(fd: Int32) -> Int32? {
            PlatformHostMetrics.socketPeerCredentials(fd: fd)?.pid
        }

        private nonisolated static func identity(at path: String) -> SocketIdentity? {
            var info = stat()
            guard lstat(path, &info) == 0 else { return nil }
            return SocketIdentity(device: info.st_dev, inode: info.st_ino)
        }
    #endif
}

actor DirectHeadlessChildLaunchCoordinator {
    enum CoordinatorError: Error {
        case unavailable
        case missingRoutingContext
    }

    private var runtime: MCPDomainRuntime?
    private var harness: DomainPrivateChildLaunchHarness?
    private var oracleAdapter: DirectHeadlessOracleAdapter?

    func configure(
        runtime: MCPDomainRuntime,
        endpointDescriptor: String,
        oracleAdapter: DirectHeadlessOracleAdapter
    ) {
        self.runtime = runtime
        self.oracleAdapter = oracleAdapter
        harness = DomainPrivateChildLaunchHarness(
            endpointDescriptor: endpointDescriptor,
            credentialStore: runtime.credentialEnvelopeStore,
            issueLaunchToken: { request in
                try await runtime.routingCoordinator.issueLaunchToken(request)
            },
            revokeLaunchToken: { tokenID in
                await runtime.routingCoordinator.revokeLaunchToken(tokenID)
            }
        )
    }

    func resolvePlan(
        toolName: String,
        arguments: [String: MCP.Value],
        securityContext: DomainToolInvocationSecurityContext
    ) async throws -> DomainChildLaunchPlan {
        guard runtime != nil, let oracleAdapter else { throw CoordinatorError.unavailable }
        if ["ask_oracle", "oracle_send", "context_builder"].contains(toolName) {
            return try await oracleAdapter.resolveChildLaunchPlan(
                toolName: toolName,
                arguments: arguments,
                securityContext: securityContext
            )
        }
        let provider = arguments["provider"]?.stringValue
            ?? arguments["model_id"]?.stringValue
            ?? arguments["agent"]?.stringValue
            ?? "headless"
        let runID = Self.resolvedRunID(
            toolName: toolName,
            arguments: arguments,
            securityContext: securityContext
        )
        return try DomainChildLaunchPlan(
            runID: runID,
            lanes: [DomainChildLaunchLanePlan(providerIdentifier: provider)]
        )
    }

    func prepare(
        plan: DomainChildLaunchPlan,
        toolName: String,
        arguments: [String: MCP.Value],
        securityContext: DomainToolInvocationSecurityContext
    ) async throws -> DomainChildLaunchCarrierBundle {
        guard let runtime, let harness else { throw CoordinatorError.unavailable }
        let registration = try await runtime.routingCoordinator.currentRegistration(
            connectionID: securityContext.connectionID
        )
        let handle = try await runtime.routingCoordinator.resolveReadContext(connection: registration)
        var carriers: [DomainChildLaunchCarrier] = []
        do {
            for lane in plan.lanes {
                let request = DomainRunLaunchReservationRequest(
                    runID: plan.runID,
                    launchID: lane.launchID,
                    oracleGroupID: plan.oracleGroupID,
                    oracleLaneID: lane.oracleLaneID,
                    oracleGroupClaimID: plan.oracleGroupClaimID,
                    context: handle.context,
                    expectedContextRevision: handle.contextRevision,
                    windowID: nil,
                    clientPrincipal: securityContext.principal.stableKey ?? securityContext.principal.displayName,
                    providerIdentifier: lane.providerIdentifier,
                    runPurpose: toolName,
                    additionalTools: Set(arguments["additional_tools"]?.arrayValue?.compactMap(\.stringValue) ?? []),
                    expectedProcessID: nil,
                    lifetime: .seconds(60)
                )
                try await carriers.append(harness.prepare(request: request))
            }
            return try DomainChildLaunchCarrierBundle(plan: plan, carriers: carriers)
        } catch {
            for carrier in carriers {
                await runtime.routingCoordinator.revokeLaunchToken(carrier.launchTokenID)
                if let envelopeID = carrier.credentialEnvelope?.envelopeID {
                    await runtime.credentialEnvelopeStore.revoke(envelopeID)
                }
            }
            throw error
        }
    }

    func revoke(plan: DomainChildLaunchPlan, bundle: DomainChildLaunchCarrierBundle?) async {
        if let runtime {
            for carrier in bundle?.carriers ?? [] {
                await runtime.routingCoordinator.revokeLaunchToken(carrier.launchTokenID)
                if let envelopeID = carrier.credentialEnvelope?.envelopeID {
                    await runtime.credentialEnvelopeStore.revoke(envelopeID)
                }
            }
        }
        await oracleAdapter?.discardPreparedInvocation(plan: plan)
    }

    nonisolated static func resolvedRunID(
        toolName: String,
        arguments: [String: MCP.Value],
        securityContext: DomainToolInvocationSecurityContext
    ) -> UUID {
        let operation = arguments["op"]?.stringValue?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let createsSession = (toolName == "agent_run" && (operation ?? "start") == "start")
            || (toolName == "agent_explore" && operation == "start")
        if createsSession { return UUID() }
        return securityContext.principal.runID ?? UUID()
    }
}
