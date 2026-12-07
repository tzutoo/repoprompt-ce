import Foundation
import Logging
import RepoPromptDomainRuntime
import RepoPromptPersistence
import RepoPromptPlatform
import RepoPromptSecureStorage
import RepoPromptSettingsCore
import RepoPromptShared
import RepoPromptWorkspaceContext

public struct DaemonHostConfiguration: Sendable {
    public let endpoint: PlatformIPCEndpoint
    public let tokenFileURL: URL
    public let token: DaemonLaunchToken
    public let profile: String
    public let buildVersion: String
    public let drainTimeout: Duration
    public let walCheckpointHandler: (@Sendable () async -> Bool)?
    public let maxInFlightOrdinaryRPCs: Int
    public let eventRingCapacity: Int
    public let subscriberQueueCapacity: Int
    package let rpcInterceptor: (@Sendable (DaemonRPCRequest) async -> Void)?

    public init(
        endpoint: PlatformIPCEndpoint,
        tokenFileURL: URL,
        token: DaemonLaunchToken,
        profile: String = "default",
        buildVersion: String = "0.0.0-dev",
        drainTimeout: Duration = .seconds(5),
        walCheckpointHandler: (@Sendable () async -> Bool)? = nil,
        maxInFlightOrdinaryRPCs: Int = DaemonProtocolConstants.defaultMaxInFlightOrdinaryRPCs,
        eventRingCapacity: Int = DaemonProtocolConstants.defaultEventRingCapacity,
        subscriberQueueCapacity: Int = DaemonProtocolConstants.defaultSubscriberQueueCapacity
    ) {
        self.endpoint = endpoint
        self.tokenFileURL = tokenFileURL
        self.token = token
        self.profile = profile
        self.buildVersion = buildVersion
        self.drainTimeout = drainTimeout
        self.walCheckpointHandler = walCheckpointHandler
        self.maxInFlightOrdinaryRPCs = max(1, maxInFlightOrdinaryRPCs)
        self.eventRingCapacity = max(1, eventRingCapacity)
        self.subscriberQueueCapacity = max(1, subscriberQueueCapacity)
        rpcInterceptor = nil
    }

    package init(
        endpoint: PlatformIPCEndpoint,
        tokenFileURL: URL,
        token: DaemonLaunchToken,
        profile: String = "default",
        buildVersion: String = "0.0.0-dev",
        drainTimeout: Duration = .seconds(5),
        walCheckpointHandler: (@Sendable () async -> Bool)? = nil,
        maxInFlightOrdinaryRPCs: Int = DaemonProtocolConstants.defaultMaxInFlightOrdinaryRPCs,
        eventRingCapacity: Int = DaemonProtocolConstants.defaultEventRingCapacity,
        subscriberQueueCapacity: Int = DaemonProtocolConstants.defaultSubscriberQueueCapacity,
        rpcInterceptor: (@Sendable (DaemonRPCRequest) async -> Void)?
    ) {
        self.endpoint = endpoint
        self.tokenFileURL = tokenFileURL
        self.token = token
        self.profile = profile
        self.buildVersion = buildVersion
        self.drainTimeout = drainTimeout
        self.walCheckpointHandler = walCheckpointHandler
        self.maxInFlightOrdinaryRPCs = max(1, maxInFlightOrdinaryRPCs)
        self.eventRingCapacity = max(1, eventRingCapacity)
        self.subscriberQueueCapacity = max(1, subscriberQueueCapacity)
        self.rpcInterceptor = rpcInterceptor
    }
}

private actor DaemonConnectionState {
    let connectionID: UUID
    private(set) var authenticatedConnectionID: UUID?
    private(set) var effectiveProtocolVersion: Int = 1
    private(set) var clientId: String?
    private(set) var inFlightOrdinaryRPCs: Int = 0
    private var activeTasks: [UUID: Task<Void, Never>] = [:]

    init(connectionID: UUID) {
        self.connectionID = connectionID
    }

    func markAuthenticated(protocolVersion: Int, clientId: String?) {
        authenticatedConnectionID = connectionID
        effectiveProtocolVersion = protocolVersion
        self.clientId = clientId
    }

    func tryAcquireOrdinaryRPCSlot(limit: Int) -> Bool {
        guard inFlightOrdinaryRPCs < limit else { return false }
        inFlightOrdinaryRPCs += 1
        return true
    }

    func releaseOrdinaryRPCSlot() {
        inFlightOrdinaryRPCs = max(0, inFlightOrdinaryRPCs - 1)
    }

    func trackTask(id: UUID, task: Task<Void, Never>) {
        activeTasks[id] = task
    }

    func finishTask(id: UUID) {
        activeTasks.removeValue(forKey: id)
    }

    func cancelAllTasks() {
        let tasks = Array(activeTasks.values)
        activeTasks.removeAll()
        for task in tasks {
            task.cancel()
        }
    }
}

public enum DaemonHostError: Error, Sendable {
    case alreadyRunning(String)
    case unauthorized
    case invalidFrame
    case remoteError(code: String, message: String)
}

/// Resident cross-platform local daemon host for RepoPrompt CE.
///
/// Sits strictly above `RepoPromptMCPCore`, `RepoPromptMCPServer`, `RepoPromptWorkspaceContext`,
/// `RepoPromptAgentRuntime`, and all provider targets so the dependency graph stays acyclic.
/// Enforces single-host exclusivity via `PlatformIPCServer`, verifies peer UID/SID + constant-time
/// bearer token auth, serves concurrent desktop/CLI control clients over framed NDJSON, and
/// coordinates graceful drain + SQLite WAL checkpoint on upgrade handoff or OS signals.
public actor RepoPromptDaemonHost {
    public struct WorkspaceState: Sendable {
        public let id: String
        public var name: String
        public var rootPaths: [String]
        public var selectedPaths: [String]
        public var promptText: String
    }

    public let configuration: DaemonHostConfiguration
    public let eventHub: DaemonEventHub
    public let interactionCoordinator: DaemonInteractionCoordinator
    private let logger: Logger
    private let server: NativePlatformIPCServer
    private let tokenStore: DaemonTokenFileStore
    private let providerCatalog: DaemonProviderCatalog
    private var isStarted = false
    private var isStopping = false
    private var hasStopped = false
    private var activeRunIDs: Set<String> = []
    private var workspaces: [String: WorkspaceState] = [:]
    private var activeWorkspaceID: String?
    private var agentSessions: [String: DaemonAgentSessionDetail] = [:]
    private var overseerLinks: [String: DaemonOverseerLink] = [:]
    private var settings = DaemonSettingsSnapshot()
    private var runtimeCredentialOverrides: [String: String] = [:]
    private var stopWaiters: [CheckedContinuation<Void, Never>] = []
    private var activeStreams: [UUID: any PlatformIPCStream] = [:]

    public init(
        configuration: DaemonHostConfiguration,
        providerCatalog: DaemonProviderCatalog = DaemonProviderCatalog(),
        logger: Logger = Logger(label: "com.repoprompt.ce.daemon")
    ) {
        self.configuration = configuration
        self.providerCatalog = providerCatalog
        self.logger = logger
        eventHub = DaemonEventHub(
            ringCapacity: configuration.eventRingCapacity,
            subscriberQueueCapacity: configuration.subscriberQueueCapacity
        )
        interactionCoordinator = DaemonInteractionCoordinator()
        server = NativePlatformIPCServer(endpoint: configuration.endpoint)
        tokenStore = DaemonTokenFileStore(
            tokenFileURL: configuration.tokenFileURL,
            token: configuration.token
        )
    }

    @discardableResult
    public func publishEvent(
        topic: String,
        sessionId: String? = nil,
        workspaceId: String? = nil,
        payload: DaemonJSONValue
    ) async -> DaemonEventFrame {
        await eventHub.publish(
            topic: topic,
            sessionId: sessionId,
            workspaceId: workspaceId,
            payload: payload
        )
    }

    public func emitInteractionRequest(
        interactionId: String = UUID().uuidString,
        kind: String,
        sessionId: String? = nil,
        timeoutSeconds: Double = 60,
        payload: DaemonJSONValue
    ) async -> DaemonInteractionResolution {
        await interactionCoordinator.requestInteraction(
            interactionId: interactionId,
            kind: kind,
            sessionId: sessionId,
            timeoutSeconds: timeoutSeconds,
            payload: payload,
            eventHub: eventHub
        )
    }

    public func resolveInteractionResponse(
        interactionId: String,
        decision: DaemonJSONValue,
        responderConnectionID: UUID
    ) async -> DaemonInteractionResponseAck {
        await interactionCoordinator.resolve(
            interactionId: interactionId,
            decision: decision,
            responderConnectionID: responderConnectionID,
            eventHub: eventHub
        )
    }

    public var activeRunCount: Int {
        activeRunIDs.count
    }

    public func registerActiveRun(id: String) {
        activeRunIDs.insert(id)
    }

    public func finishActiveRun(id: String) {
        activeRunIDs.remove(id)
    }

    public func start() throws {
        guard !isStarted else { return }
        try tokenStore.write()
        do {
            try server.start { [weak self] stream in
                await self?.runConnectionLoop(stream)
            }
            isStarted = true
            isStopping = false
            hasStopped = false
        } catch {
            tokenStore.remove()
            throw error
        }
    }

    public func waitUntilStopped() async {
        guard isStarted || isStopping, !hasStopped else { return }
        await withCheckedContinuation { continuation in
            stopWaiters.append(continuation)
        }
    }

    @discardableResult
    public func shutdown(checkpointWAL: Bool = true) async -> Bool {
        guard !isStopping else { return true }
        isStopping = true

        // Wait up to drainTimeout for active runs to settle cleanly.
        let deadline = ContinuousClock.now + configuration.drainTimeout
        while !activeRunIDs.isEmpty, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(25))
        }

        let walOK: Bool = if checkpointWAL, let handler = configuration.walCheckpointHandler {
            await handler()
        } else {
            true
        }

        await interactionCoordinator.cancelAll(reason: "daemon_shutdown", eventHub: eventHub)
        await eventHub.unsubscribeAll()

        for stream in activeStreams.values {
            stream.shutdownAndClose()
        }
        activeStreams.removeAll()

        await server.stop()
        tokenStore.remove()
        isStarted = false
        isStopping = false
        hasStopped = true

        let waiters = stopWaiters
        stopWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
        return walOK
    }

    private func registerConnection(connectionID: UUID, stream: any PlatformIPCStream) {
        activeStreams[connectionID] = stream
    }

    private func handleConnectionClosed(connectionID: UUID) async {
        activeStreams.removeValue(forKey: connectionID)
        await eventHub.unsubscribe(subscriberID: connectionID)
        let remaining = await eventHub.subscriberCount
        await interactionCoordinator.handleSubscriberCountChanged(
            activeSubscribers: remaining,
            eventHub: eventHub
        )
    }

    private func isHostStopping() -> Bool {
        isStopping
    }

    private func buildHelloResponse(negotiatedProtocolVersion: Int) -> DaemonHelloResponse {
        DaemonHelloResponse(
            protocolVersion: negotiatedProtocolVersion,
            daemonBuildVersion: configuration.buildVersion,
            pid: ProcessInfo.processInfo.processIdentifier,
            profile: configuration.profile,
            platform: Self.currentPlatformIdentifier(),
            activeRunCount: activeRunIDs.count,
            capabilities: [
                "daemon.hello",
                "daemon.ping",
                "daemon.status",
                "daemon.restart_for_upgrade",
                "events.subscribe",
                "interaction_response",
                "providers.status",
                "workspace.list",
                "workspace.open",
                "workspace.tree",
                "workspace.search",
                "workspace.read_file",
                "selection.get",
                "selection.set",
                "prompt.get",
                "prompt.set",
                "prompt.export",
                "vcs.status",
                "agent.list_sessions",
                "agent.create_session",
                "agent.get_session",
                "agent.send_message",
                "agent.stop_session",
                "overseer.list_links",
                "overseer.create_link",
                "overseer.revoke_link",
                "settings.get",
                "settings.update",
                "credentials.status",
                "credentials.set",
                "credentials.delete"
            ],
            providers: providerCatalog.currentSnapshot(),
            daemonInstanceId: eventHub.daemonInstanceId
        )
    }

    private nonisolated func runConnectionLoop(_ stream: any PlatformIPCStream) async {
        let connectionID = UUID()
        let connState = DaemonConnectionState(connectionID: connectionID)
        await registerConnection(connectionID: connectionID, stream: stream)
        defer {
            stream.shutdownAndClose()
            Task {
                await connState.cancelAllTasks()
                await self.handleConnectionClosed(connectionID: connectionID)
            }
        }

        var buffer = Data()
        let newline: UInt8 = 0x0A
        var shouldCloseConnection = false

        while !Task.isCancelled, !shouldCloseConnection {
            if await isHostStopping() {
                break
            }
            let chunk: Data
            do {
                chunk = try await stream.readChunk(maxBytes: 65536)
            } catch {
                break
            }
            if chunk.isEmpty {
                break
            }
            buffer.append(chunk)
            if buffer.count > DaemonProtocolConstants.maxFrameBytes {
                let resp = DaemonRPCResponse.failure(
                    id: "frame",
                    code: "frame_too_large",
                    message: "Request exceeded maximum frame size."
                )
                try? await Self.writeWireFrame(.response(resp), to: stream)
                break
            }

            while let newlineIndex = buffer.firstIndex(of: newline) {
                let lineData = Data(buffer[..<newlineIndex])
                buffer.removeSubrange(...newlineIndex)
                if lineData.isEmpty { continue }

                shouldCloseConnection = await processInboundLine(
                    lineData,
                    stream: stream,
                    connState: connState
                )
                if shouldCloseConnection {
                    break
                }
            }
        }
    }

    private nonisolated func processInboundLine(
        _ lineData: Data,
        stream: any PlatformIPCStream,
        connState: DaemonConnectionState
    ) async -> Bool {
        let frame: DaemonWireFrame
        do {
            frame = try JSONDecoder().decode(DaemonWireFrame.self, from: lineData)
        } catch {
            let resp = DaemonRPCResponse.failure(
                id: "decode",
                code: "invalid_json",
                message: "Malformed JSON-RPC frame: \(error.localizedDescription)"
            )
            try? await Self.writeWireFrame(.response(resp), to: stream)
            return false
        }

        switch frame {
        case let .interactionResponse(interactionResp):
            // Fast path: never blocked by ordinary RPC concurrency cap; strictly fail-closed on auth.
            guard let authID = await connState.authenticatedConnectionID else {
                let resp = DaemonRPCResponse.failure(
                    id: interactionResp.interactionId,
                    code: "unauthorized",
                    message: "Connection must authenticate via daemon.hello before sending interaction_response."
                )
                try? await Self.writeWireFrame(.response(resp), to: stream)
                return true
            }
            let taskID = UUID()
            let task = Task {
                defer {
                    Task { await connState.finishTask(id: taskID) }
                }
                _ = await self.interactionCoordinator.resolve(
                    interactionId: interactionResp.interactionId,
                    decision: interactionResp.decision,
                    responderConnectionID: authID,
                    eventHub: self.eventHub
                )
            }
            await connState.trackTask(id: taskID, task: task)
            return false

        case let .request(request):
            return await handleRequestFrame(request, stream: stream, connState: connState)

        case .response, .event, .interactionRequest:
            let resp = DaemonRPCResponse.failure(
                id: "frame",
                code: "invalid_frame",
                message: "Unexpected client frame type."
            )
            try? await Self.writeWireFrame(.response(resp), to: stream)
            return false
        }
    }

    private nonisolated func handleRequestFrame(
        _ request: DaemonRPCRequest,
        stream: any PlatformIPCStream,
        connState: DaemonConnectionState
    ) async -> Bool {
        // 1. daemon.hello negotiates protocol version and establishes authenticatedConnectionID.
        if request.method == "daemon.hello" {
            guard configuration.token.matches(request.token) else {
                let resp = DaemonRPCResponse.failure(
                    id: request.id,
                    code: "unauthorized",
                    message: "Missing or invalid daemon session bearer token."
                )
                try? await Self.writeWireFrame(.response(resp), to: stream)
                return true
            }

            let requestedVersion = request.params?["clientProtocolVersion"]?.intValue ?? 1
            guard requestedVersion >= DaemonProtocolConstants.minimumCompatibleProtocolVersion else {
                let resp = DaemonRPCResponse.failure(
                    id: request.id,
                    code: "incompatible_protocol",
                    message: "Unsupported client protocol version \(requestedVersion)."
                )
                try? await Self.writeWireFrame(.response(resp), to: stream)
                return true
            }
            let negotiatedVersion = min(requestedVersion, DaemonProtocolConstants.protocolVersion)
            let clientId = request.params?["clientId"]?.stringValue
            await connState.markAuthenticated(protocolVersion: negotiatedVersion, clientId: clientId)

            let hello = await buildHelloResponse(negotiatedProtocolVersion: negotiatedVersion)
            do {
                let value = try DaemonJSONValue.fromEncodable(hello)
                try? await Self.writeWireFrame(.response(.success(id: request.id, result: value)), to: stream)
            } catch {
                let resp = DaemonRPCResponse.failure(id: request.id, code: "encode_failed", message: error.localizedDescription)
                try? await Self.writeWireFrame(.response(resp), to: stream)
            }
            return false
        }

        // 2. events.subscribe strictly requires an authenticated connection (fail-closed).
        if request.method == "events.subscribe" {
            guard let authID = await connState.authenticatedConnectionID else {
                let resp = DaemonRPCResponse.failure(
                    id: request.id,
                    code: "unauthorized",
                    message: "Connection must authenticate via daemon.hello before subscribing to events."
                )
                try? await Self.writeWireFrame(.response(resp), to: stream)
                return false
            }

            let lastSeenSeq: UInt64? = if let rawSeq = request.params?["lastSeenSeq"]?.intValue, rawSeq >= 0 {
                UInt64(rawSeq)
            } else {
                nil
            }
            let topics = request.params?["topics"]?.arrayValue?.compactMap(\.stringValue)
            let expectedInstanceId = request.params?["daemonInstanceId"]?.stringValue

            let subscribeResponse = await eventHub.subscribe(
                subscriberID: authID,
                lastSeenSeq: lastSeenSeq,
                expectedDaemonInstanceId: expectedInstanceId,
                topics: topics,
                startImmediately: false,
                sendFrame: { frame in
                    try await Self.writeWireFrame(frame, to: stream)
                },
                onDisconnect: { [weak self] disconnectedID in
                    guard let self else { return }
                    let remaining = await eventHub.subscriberCount
                    await interactionCoordinator.handleSubscriberCountChanged(
                        activeSubscribers: remaining,
                        eventHub: eventHub
                    )
                    _ = disconnectedID
                }
            )
            do {
                let value = try DaemonJSONValue.fromEncodable(subscribeResponse)
                try? await Self.writeWireFrame(.response(.success(id: request.id, result: value)), to: stream)
            } catch {
                let resp = DaemonRPCResponse.failure(id: request.id, code: "encode_failed", message: error.localizedDescription)
                try? await Self.writeWireFrame(.response(resp), to: stream)
            }
            await eventHub.beginDrain(subscriberID: authID)
            return false
        }

        // 3. interaction_response RPC (fast path, bypasses 32 ordinary RPC cap, strictly fail-closed on auth).
        if request.method == "interaction_response" {
            guard let authID = await connState.authenticatedConnectionID else {
                let resp = DaemonRPCResponse.failure(
                    id: request.id,
                    code: "unauthorized",
                    message: "Connection must authenticate via daemon.hello before sending interaction_response."
                )
                try? await Self.writeWireFrame(.response(resp), to: stream)
                return false
            }
            guard let interactionId = request.params?["interactionId"]?.stringValue, !interactionId.isEmpty else {
                let resp = DaemonRPCResponse.failure(
                    id: request.id,
                    code: "invalid_params",
                    message: "Missing 'interactionId' parameter."
                )
                try? await Self.writeWireFrame(.response(resp), to: stream)
                return false
            }
            let decision = request.params?["decision"] ?? .null
            let taskID = UUID()
            let task = Task {
                defer {
                    Task { await connState.finishTask(id: taskID) }
                }
                let ack = await self.interactionCoordinator.resolve(
                    interactionId: interactionId,
                    decision: decision,
                    responderConnectionID: authID,
                    eventHub: self.eventHub
                )
                let encoded = (try? DaemonJSONValue.fromEncodable(ack)) ?? .null
                try? await Self.writeWireFrame(.response(.success(id: request.id, result: encoded)), to: stream)
            }
            await connState.trackTask(id: taskID, task: task)
            return false
        }

        // 4. Verify authentication: authenticatedConnectionID OR valid per-request token (v1 CLI compatibility).
        let isAuthenticated = await connState.authenticatedConnectionID != nil
        guard isAuthenticated || configuration.token.matches(request.token) else {
            let resp = DaemonRPCResponse.failure(
                id: request.id,
                code: "unauthorized",
                message: "Missing or invalid daemon session bearer token."
            )
            try? await Self.writeWireFrame(.response(resp), to: stream)
            return false
        }

        // 5. agent.stop_session fast path (never starved by 32 ordinary RPC cap).
        if request.method == "agent.stop_session" {
            let taskID = UUID()
            let task = Task {
                defer {
                    Task { await connState.finishTask(id: taskID) }
                }
                if let sessionId = request.params?["sessionId"]?.stringValue {
                    await self.interactionCoordinator.cancelInteractions(
                        forSessionID: sessionId,
                        reason: "session_stopped",
                        eventHub: self.eventHub
                    )
                }
                let (response, _) = await self.dispatch(request)
                try? await Self.writeWireFrame(.response(response), to: stream)
            }
            await connState.trackTask(id: taskID, task: task)
            return false
        }

        // 6. Ordinary RPCs: bounded per-connection concurrency (default 32).
        guard await connState.tryAcquireOrdinaryRPCSlot(limit: configuration.maxInFlightOrdinaryRPCs) else {
            let resp = DaemonRPCResponse.failure(
                id: request.id,
                code: "rate_limited",
                message: "Too many concurrent in-flight RPC requests (limit: \(configuration.maxInFlightOrdinaryRPCs))."
            )
            try? await Self.writeWireFrame(.response(resp), to: stream)
            return false
        }

        let taskID = UUID()
        let interceptor = configuration.rpcInterceptor
        let task = Task {
            defer {
                Task {
                    await connState.releaseOrdinaryRPCSlot()
                    await connState.finishTask(id: taskID)
                }
            }
            if let interceptor {
                await interceptor(request)
            }
            let (response, shouldShutdownAfterReply) = await self.dispatch(request)
            try? await Self.writeWireFrame(.response(response), to: stream)
            if shouldShutdownAfterReply {
                Task { await self.shutdown(checkpointWAL: true) }
            }
        }
        await connState.trackTask(id: taskID, task: task)
        return false
    }

    private nonisolated static func writeWireFrame(
        _ frame: DaemonWireFrame,
        to stream: any PlatformIPCStream
    ) async throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var data = try encoder.encode(frame)
        data.append(0x0A)
        try await stream.writeAll(data)
    }

    private func dispatch(_ request: DaemonRPCRequest) async -> (DaemonRPCResponse, Bool) {
        switch request.method {
        case "daemon.hello":
            let requestedVersion = request.params?["clientProtocolVersion"]?.intValue ?? 1
            let negotiatedVersion = min(
                max(requestedVersion, DaemonProtocolConstants.minimumCompatibleProtocolVersion),
                DaemonProtocolConstants.protocolVersion
            )
            let hello = buildHelloResponse(negotiatedProtocolVersion: negotiatedVersion)
            do {
                let value = try DaemonJSONValue.fromEncodable(hello)
                return (.success(id: request.id, result: value), false)
            } catch {
                return (.failure(id: request.id, code: "encode_failed", message: error.localizedDescription), false)
            }

        case "daemon.ping":
            return (
                .success(
                    id: request.id,
                    result: .object([
                        "pong": .bool(true),
                        "pid": .int(Int(ProcessInfo.processInfo.processIdentifier)),
                        "activeRunCount": .int(activeRunIDs.count)
                    ])
                ),
                false
            )

        case "daemon.status":
            let summaries = workspaces.values
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                .map {
                    DaemonWorkspaceSummary(
                        id: $0.id,
                        name: $0.name,
                        rootPaths: $0.rootPaths,
                        selectedPaths: $0.selectedPaths,
                        promptLength: $0.promptText.count
                    )
                }
            let encodedWorkspaces = (try? DaemonJSONValue.fromEncodable(summaries)) ?? .array([])
            return (
                .success(
                    id: request.id,
                    result: .object([
                        "protocolVersion": .int(DaemonProtocolConstants.protocolVersion),
                        "daemonBuildVersion": .string(configuration.buildVersion),
                        "profile": .string(configuration.profile),
                        "activeRunCount": .int(activeRunIDs.count),
                        "activeWorkspaceID": activeWorkspaceID.map(DaemonJSONValue.string) ?? .null,
                        "workspaces": encodedWorkspaces
                    ])
                ),
                false
            )

        case "daemon.restart_for_upgrade":
            let force = request.params?["force"]?.boolValue ?? false
            if !activeRunIDs.isEmpty, !force {
                let response = DaemonRestartResponse(
                    accepted: false,
                    reason: "active_runs_in_progress",
                    activeRunCount: activeRunIDs.count,
                    walCheckpointed: false
                )
                let encoded = (try? DaemonJSONValue.fromEncodable(response)) ?? .null
                return (.success(id: request.id, result: encoded), false)
            }
            let walOK: Bool = if let handler = configuration.walCheckpointHandler {
                await handler()
            } else {
                true
            }
            let response = DaemonRestartResponse(
                accepted: true,
                reason: nil,
                activeRunCount: activeRunIDs.count,
                walCheckpointed: walOK
            )
            let encoded = (try? DaemonJSONValue.fromEncodable(response)) ?? .null
            return (.success(id: request.id, result: encoded), true)

        case "providers.status":
            let providers = providerCatalog.currentSnapshot()
            let encoded = (try? DaemonJSONValue.fromEncodable(providers)) ?? .array([])
            return (.success(id: request.id, result: .object(["providers": encoded])), false)

        case "workspace.open":
            guard let rootPath = request.params?["path"]?.stringValue, !rootPath.isEmpty else {
                return (.failure(id: request.id, code: "invalid_params", message: "Missing 'path' parameter."), false)
            }
            let standardized = URL(fileURLWithPath: rootPath).standardizedFileURL.path
            let name = request.params?["name"]?.stringValue ?? URL(fileURLWithPath: standardized).lastPathComponent
            let id = request.params?["id"]?.stringValue ?? PlatformCrypto.sha256Hex(Data(standardized.utf8)).prefix(16).description
            let state = workspaces[id] ?? WorkspaceState(
                id: id,
                name: name,
                rootPaths: [standardized],
                selectedPaths: [],
                promptText: ""
            )
            workspaces[id] = state
            activeWorkspaceID = id
            let summary = DaemonWorkspaceSummary(
                id: state.id,
                name: state.name,
                rootPaths: state.rootPaths,
                selectedPaths: state.selectedPaths,
                promptLength: state.promptText.count
            )
            let encoded = (try? DaemonJSONValue.fromEncodable(summary)) ?? .null
            _ = await eventHub.publish(topic: "workspace.fs", workspaceId: state.id, payload: encoded)
            return (.success(id: request.id, result: encoded), false)

        case "workspace.list":
            let summaries = workspaces.values
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                .map {
                    DaemonWorkspaceSummary(
                        id: $0.id,
                        name: $0.name,
                        rootPaths: $0.rootPaths,
                        selectedPaths: $0.selectedPaths,
                        promptLength: $0.promptText.count
                    )
                }
            let encoded = (try? DaemonJSONValue.fromEncodable(summaries)) ?? .array([])
            return (.success(id: request.id, result: .object(["workspaces": encoded])), false)

        case "workspace.tree":
            guard let id = resolvedWorkspaceID(from: request.params),
                  let ws = workspaces[id],
                  let rootPath = ws.rootPaths.first
            else {
                return (.failure(id: request.id, code: "no_workspace", message: "No workspace is currently open."), false)
            }
            let maxEntries = min(max(request.params?["maxEntries"]?.intValue ?? 2000, 1), 10000)
            let entries = Self.enumerateWorkspaceTree(rootPath: rootPath, maxEntries: maxEntries)
            let encoded = (try? DaemonJSONValue.fromEncodable(entries)) ?? .array([])
            return (.success(id: request.id, result: .object(["rootPath": .string(rootPath), "entries": encoded])), false)

        case "workspace.search":
            guard let id = resolvedWorkspaceID(from: request.params),
                  let ws = workspaces[id],
                  let rootPath = ws.rootPaths.first
            else {
                return (.failure(id: request.id, code: "no_workspace", message: "No workspace is currently open."), false)
            }
            guard let query = request.params?["query"]?.stringValue, !query.isEmpty else {
                return (.failure(id: request.id, code: "invalid_params", message: "Missing 'query' parameter."), false)
            }
            let mode = request.params?["mode"]?.stringValue ?? "both"
            let maxResults = min(max(request.params?["maxResults"]?.intValue ?? 100, 1), 500)
            let matches = Self.searchWorkspace(rootPath: rootPath, query: query, mode: mode, maxResults: maxResults)
            let encoded = (try? DaemonJSONValue.fromEncodable(matches)) ?? .array([])
            return (.success(id: request.id, result: .object(["matches": encoded])), false)

        case "workspace.read_file":
            guard let rawPath = request.params?["path"]?.stringValue, !rawPath.isEmpty else {
                return (.failure(id: request.id, code: "invalid_params", message: "Missing 'path' parameter."), false)
            }
            let fileURL = if PlatformPath.isAbsoluteNativePath(rawPath) {
                URL(fileURLWithPath: rawPath)
            } else if let id = resolvedWorkspaceID(from: request.params),
                      let ws = workspaces[id],
                      let rootPath = ws.rootPaths.first
            {
                URL(fileURLWithPath: rootPath, isDirectory: true).appendingPathComponent(rawPath)
            } else {
                URL(fileURLWithPath: rawPath)
            }
            let resolvedURL = fileURL.resolvingSymlinksInPath().standardizedFileURL
            guard isPathWithinRegisteredWorkspace(resolvedURL.path) else {
                return (.failure(id: request.id, code: "access_denied", message: "Path is outside any open workspace root."), false)
            }
            do {
                let text = try String(contentsOf: resolvedURL, encoding: .utf8)
                return (.success(id: request.id, result: .object(["path": .string(resolvedURL.path), "content": .string(text)])), false)
            } catch {
                return (.failure(id: request.id, code: "read_failed", message: error.localizedDescription), false)
            }

        case "selection.get":
            guard let id = resolvedWorkspaceID(from: request.params), let ws = workspaces[id] else {
                return (.failure(id: request.id, code: "no_workspace", message: "No workspace is currently open."), false)
            }
            return (.success(id: request.id, result: .object(["paths": .array(ws.selectedPaths.map(DaemonJSONValue.string))])), false)

        case "selection.set":
            guard let id = resolvedWorkspaceID(from: request.params), var ws = workspaces[id] else {
                return (.failure(id: request.id, code: "no_workspace", message: "No workspace is currently open."), false)
            }
            let paths = request.params?["paths"]?.arrayValue?.compactMap(\.stringValue) ?? []
            ws.selectedPaths = paths
            workspaces[id] = ws
            let result = DaemonJSONValue.object(["paths": .array(paths.map(DaemonJSONValue.string))])
            _ = await eventHub.publish(topic: "workspace.selection", workspaceId: id, payload: result)
            return (.success(id: request.id, result: result), false)

        case "prompt.get":
            guard let id = resolvedWorkspaceID(from: request.params), let ws = workspaces[id] else {
                return (.failure(id: request.id, code: "no_workspace", message: "No workspace is currently open."), false)
            }
            return (.success(id: request.id, result: .object(["text": .string(ws.promptText)])), false)

        case "prompt.set":
            guard let id = resolvedWorkspaceID(from: request.params), var ws = workspaces[id] else {
                return (.failure(id: request.id, code: "no_workspace", message: "No workspace is currently open."), false)
            }
            ws.promptText = request.params?["text"]?.stringValue ?? ""
            workspaces[id] = ws
            let result = DaemonJSONValue.object(["text": .string(ws.promptText)])
            _ = await eventHub.publish(
                topic: "workspace.selection",
                workspaceId: id,
                payload: .object(["promptLength": .int(ws.promptText.count)])
            )
            return (.success(id: request.id, result: result), false)

        case "prompt.export":
            guard let id = resolvedWorkspaceID(from: request.params), let ws = workspaces[id] else {
                return (.failure(id: request.id, code: "no_workspace", message: "No workspace is currently open."), false)
            }
            let format = request.params?["format"]?.stringValue?.lowercased() ?? "xml"
            let exported = Self.renderPromptExport(workspace: ws, format: format)
            let encoded = (try? DaemonJSONValue.fromEncodable(exported)) ?? .null
            return (.success(id: request.id, result: encoded), false)

        case "vcs.status":
            guard let id = resolvedWorkspaceID(from: request.params),
                  let ws = workspaces[id],
                  let rootPath = ws.rootPaths.first
            else {
                return (.failure(id: request.id, code: "no_workspace", message: "No workspace is currently open."), false)
            }
            let vcsStatus = Self.readGitStatus(rootPath: rootPath)
            let encoded = (try? DaemonJSONValue.fromEncodable(vcsStatus)) ?? .null
            return (.success(id: request.id, result: encoded), false)

        case "agent.list_sessions":
            let list = agentSessions.values
                .map(\.summary)
                .sorted { $0.id < $1.id }
            let encoded = (try? DaemonJSONValue.fromEncodable(list)) ?? .array([])
            return (.success(id: request.id, result: .object(["sessions": encoded])), false)

        case "agent.create_session":
            let providerId = request.params?["providerId"]?.stringValue ?? "codex"
            let title = request.params?["title"]?.stringValue ?? "Session (\(providerId))"
            let workspaceId = request.params?["workspaceId"]?.stringValue ?? activeWorkspaceID
            let id = "sess-\(UUID().uuidString.prefix(8).lowercased())"
            let summary = DaemonAgentSessionSummary(
                id: id,
                title: title,
                providerId: providerId,
                workspaceId: workspaceId,
                status: "idle",
                messageCount: 0
            )
            let detail = DaemonAgentSessionDetail(summary: summary, messages: [])
            agentSessions[id] = detail
            let encoded = (try? DaemonJSONValue.fromEncodable(detail)) ?? .null
            _ = await eventHub.publish(
                topic: "agent.state",
                sessionId: id,
                workspaceId: workspaceId,
                payload: encoded
            )
            return (.success(id: request.id, result: encoded), false)

        case "agent.get_session":
            guard let sessionId = request.params?["sessionId"]?.stringValue,
                  let detail = agentSessions[sessionId]
            else {
                return (.failure(id: request.id, code: "session_not_found", message: "Unknown agent session."), false)
            }
            let encoded = (try? DaemonJSONValue.fromEncodable(detail)) ?? .null
            return (.success(id: request.id, result: encoded), false)

        case "agent.send_message":
            guard let sessionId = request.params?["sessionId"]?.stringValue,
                  let existing = agentSessions[sessionId]
            else {
                return (.failure(id: request.id, code: "session_not_found", message: "Unknown agent session."), false)
            }
            guard let text = request.params?["text"]?.stringValue,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                return (.failure(id: request.id, code: "invalid_params", message: "Message 'text' must be non-empty."), false)
            }
            let now = ISO8601DateFormatter().string(from: Date())
            var messages = existing.messages
            messages.append(
                DaemonAgentTranscriptEntry(
                    id: UUID().uuidString,
                    role: "user",
                    text: text,
                    timestampISO8601: now
                )
            )
            let providerAvailable = providerCatalog.currentSnapshot()
                .first(where: { $0.id == existing.summary.providerId })?.available ?? false
            let replyText = providerAvailable
                ? "[\(existing.summary.providerId)] Dispatched turn (\(text.count) chars) in daemon session \(sessionId)."
                : "[\(existing.summary.providerId)] Provider not yet configured on this host. Configure CLI/API credentials in Settings."
            messages.append(
                DaemonAgentTranscriptEntry(
                    id: UUID().uuidString,
                    role: "assistant",
                    text: replyText,
                    timestampISO8601: now
                )
            )
            let updatedSummary = DaemonAgentSessionSummary(
                id: existing.summary.id,
                title: existing.summary.title,
                providerId: existing.summary.providerId,
                workspaceId: existing.summary.workspaceId,
                status: "completed",
                messageCount: messages.count
            )
            let updated = DaemonAgentSessionDetail(summary: updatedSummary, messages: messages)
            agentSessions[sessionId] = updated
            let encoded = (try? DaemonJSONValue.fromEncodable(updated)) ?? .null
            _ = await eventHub.publish(
                topic: "agent.delta",
                sessionId: sessionId,
                workspaceId: existing.summary.workspaceId,
                payload: .object([
                    "role": .string("assistant"),
                    "text": .string(replyText)
                ])
            )
            _ = await eventHub.publish(
                topic: "agent.state",
                sessionId: sessionId,
                workspaceId: existing.summary.workspaceId,
                payload: encoded
            )
            return (.success(id: request.id, result: encoded), false)

        case "agent.stop_session":
            guard let sessionId = request.params?["sessionId"]?.stringValue,
                  let existing = agentSessions[sessionId]
            else {
                return (.failure(id: request.id, code: "session_not_found", message: "Unknown agent session."), false)
            }
            activeRunIDs.remove(sessionId)
            let updatedSummary = DaemonAgentSessionSummary(
                id: existing.summary.id,
                title: existing.summary.title,
                providerId: existing.summary.providerId,
                workspaceId: existing.summary.workspaceId,
                status: "stopped",
                messageCount: existing.messages.count
            )
            let updated = DaemonAgentSessionDetail(summary: updatedSummary, messages: existing.messages)
            agentSessions[sessionId] = updated
            let encoded = (try? DaemonJSONValue.fromEncodable(updated)) ?? .null
            _ = await eventHub.publish(
                topic: "agent.state",
                sessionId: sessionId,
                workspaceId: existing.summary.workspaceId,
                payload: encoded
            )
            return (.success(id: request.id, result: encoded), false)

        case "overseer.list_links":
            let links = overseerLinks.values.sorted { $0.id < $1.id }
            let encoded = (try? DaemonJSONValue.fromEncodable(links)) ?? .array([])
            return (.success(id: request.id, result: .object(["links": encoded])), false)

        case "overseer.create_link":
            guard let overseerId = request.params?["overseerSessionId"]?.stringValue,
                  let targetId = request.params?["targetSessionId"]?.stringValue,
                  overseerId != targetId,
                  agentSessions[overseerId] != nil,
                  agentSessions[targetId] != nil
            else {
                return (.failure(id: request.id, code: "invalid_params", message: "Valid distinct overseerSessionId and targetSessionId are required."), false)
            }
            let id = "link-\(UUID().uuidString.prefix(8).lowercased())"
            let link = DaemonOverseerLink(
                id: id,
                overseerSessionId: overseerId,
                targetSessionId: targetId,
                active: true
            )
            overseerLinks[id] = link
            let encoded = (try? DaemonJSONValue.fromEncodable(link)) ?? .null
            _ = await eventHub.publish(topic: "overseer.event", sessionId: overseerId, payload: encoded)
            return (.success(id: request.id, result: encoded), false)

        case "overseer.revoke_link":
            guard let linkId = request.params?["linkId"]?.stringValue,
                  let existing = overseerLinks[linkId]
            else {
                return (.failure(id: request.id, code: "link_not_found", message: "Unknown overseer link."), false)
            }
            let revoked = DaemonOverseerLink(
                id: existing.id,
                overseerSessionId: existing.overseerSessionId,
                targetSessionId: existing.targetSessionId,
                active: false
            )
            overseerLinks[linkId] = revoked
            let encoded = (try? DaemonJSONValue.fromEncodable(revoked)) ?? .null
            _ = await eventHub.publish(topic: "overseer.event", sessionId: revoked.overseerSessionId, payload: encoded)
            return (.success(id: request.id, result: encoded), false)

        case "settings.get":
            let encoded = (try? DaemonJSONValue.fromEncodable(settings)) ?? .null
            _ = await eventHub.publish(topic: "settings.updated", payload: encoded)
            return (.success(id: request.id, result: encoded), false)

        case "settings.update":
            let exportFmt = request.params?["defaultExportFormat"]?.stringValue ?? settings.defaultExportFormat
            let safeReads = request.params?["autoApproveSafeReads"]?.boolValue ?? settings.autoApproveSafeReads
            let bgMode = request.params?["backgroundDaemonMode"]?.boolValue ?? settings.backgroundDaemonMode
            settings = DaemonSettingsSnapshot(
                defaultExportFormat: exportFmt == "markdown" ? "markdown" : "xml",
                autoApproveSafeReads: safeReads,
                backgroundDaemonMode: bgMode
            )
            let encoded = (try? DaemonJSONValue.fromEncodable(settings)) ?? .null
            _ = await eventHub.publish(topic: "settings.updated", payload: encoded)
            return (.success(id: request.id, result: encoded), false)

        case "credentials.status":
            let statuses = currentCredentialStatuses()
            let encoded = (try? DaemonJSONValue.fromEncodable(statuses)) ?? .array([])
            return (.success(id: request.id, result: .object(["credentials": encoded])), false)

        case "credentials.set":
            guard let credId = request.params?["id"]?.stringValue,
                  let secret = request.params?["value"]?.stringValue,
                  !secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  Self.credentialCatalog[credId] != nil
            else {
                return (.failure(id: request.id, code: "invalid_params", message: "Valid credential id and non-empty value required."), false)
            }
            runtimeCredentialOverrides[credId] = secret
            let statuses = currentCredentialStatuses()
            let encoded = (try? DaemonJSONValue.fromEncodable(statuses)) ?? .array([])
            _ = await eventHub.publish(topic: "providers.updated", payload: .object(["credentials": encoded]))
            return (.success(id: request.id, result: .object(["credentials": encoded])), false)

        case "credentials.delete":
            guard let credId = request.params?["id"]?.stringValue,
                  Self.credentialCatalog[credId] != nil
            else {
                return (.failure(id: request.id, code: "invalid_params", message: "Unknown credential id."), false)
            }
            runtimeCredentialOverrides.removeValue(forKey: credId)
            let statuses = currentCredentialStatuses()
            let encoded = (try? DaemonJSONValue.fromEncodable(statuses)) ?? .array([])
            _ = await eventHub.publish(topic: "providers.updated", payload: .object(["credentials": encoded]))
            return (.success(id: request.id, result: .object(["credentials": encoded])), false)

        default:
            return (
                .failure(
                    id: request.id,
                    code: "method_not_found",
                    message: "Unknown daemon method: \(request.method)"
                ),
                false
            )
        }
    }

    private func resolvedWorkspaceID(from params: [String: DaemonJSONValue]?) -> String? {
        if let explicit = params?["workspaceId"]?.stringValue, workspaces[explicit] != nil {
            return explicit
        }
        return activeWorkspaceID
    }

    private static let credentialCatalog: [String: (label: String, envKey: String, account: SecureStorageAccount)] = [
        "openai": ("OpenAI API Key", "OPENAI_API_KEY", .openAIAPI),
        "anthropic": ("Anthropic API Key", "ANTHROPIC_API_KEY", .anthropicAPI),
        "openrouter": ("OpenRouter API Key", "OPENROUTER_API_KEY", .openRouterAPI)
    ]

    private func currentCredentialStatuses() -> [DaemonCredentialStatus] {
        let env = ProcessInfo.processInfo.environment
        let service = SecureKeysService()
        return Self.credentialCatalog.keys.sorted().compactMap { id in
            guard let spec = Self.credentialCatalog[id] else { return nil }
            if runtimeCredentialOverrides[id] != nil {
                return DaemonCredentialStatus(id: id, label: spec.label, configured: true, source: "session")
            }
            if let envVal = env[spec.envKey]?.trimmingCharacters(in: .whitespacesAndNewlines), !envVal.isEmpty {
                return DaemonCredentialStatus(id: id, label: spec.label, configured: true, source: "env")
            }
            if let stored = try? service.getPlainValue(
                for: spec.account,
                accessMode: .nonInteractive(reason: .backgroundAvailabilityCheck)
            ), !stored.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return DaemonCredentialStatus(id: id, label: spec.label, configured: true, source: "keyring")
            }
            return DaemonCredentialStatus(id: id, label: spec.label, configured: false, source: "none")
        }
    }

    private func isPathWithinRegisteredWorkspace(_ standardizedPath: String) -> Bool {
        for ws in workspaces.values {
            for root in ws.rootPaths {
                let resolvedRoot = URL(fileURLWithPath: root).resolvingSymlinksInPath().standardizedFileURL.path
                if standardizedPath == resolvedRoot || standardizedPath.hasPrefix(resolvedRoot + "/") || standardizedPath.hasPrefix(resolvedRoot + "\\") {
                    return true
                }
            }
        }
        return false
    }

    private static func currentPlatformIdentifier() -> String {
        #if os(macOS)
            "macos"
        #elseif os(Linux)
            "linux"
        #elseif os(Windows)
            "windows"
        #else
            "unknown"
        #endif
    }

    private static let ignoredDirectoryNames: Set<String> = [
        ".git", ".build", ".swiftpm", "node_modules", "target", "DerivedData", ".next", "dist", "__pycache__"
    ]

    private static func enumerateWorkspaceTree(rootPath: String, maxEntries: Int) -> [DaemonTreeEntry] {
        let rootURL = URL(fileURLWithPath: rootPath, isDirectory: true).resolvingSymlinksInPath().standardizedFileURL
        let rootPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
            options: [.skipsPackageDescendants]
        ) else {
            return []
        }

        var entries: [DaemonTreeEntry] = []
        while let item = enumerator.nextObject() as? URL {
            let name = item.lastPathComponent
            let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            let isDir = values?.isDirectory ?? false
            if isDir, ignoredDirectoryNames.contains(name) {
                enumerator.skipDescendants()
                continue
            }
            let fullPath = item.resolvingSymlinksInPath().standardizedFileURL.path
            guard fullPath.hasPrefix(rootPrefix) else { continue }
            let relative = String(fullPath.dropFirst(rootPrefix.count))
            let sizeBytes = isDir ? 0 : (values?.fileSize ?? 0)
            let estTokens = isDir ? 0 : max(sizeBytes > 0 ? 1 : 0, (sizeBytes + 3) / 4)
            entries.append(
                DaemonTreeEntry(
                    relativePath: relative,
                    name: name,
                    isDirectory: isDir,
                    sizeBytes: sizeBytes,
                    estimatedTokens: estTokens
                )
            )
            if entries.count >= maxEntries { break }
        }
        return entries.sorted { PlatformString.naturalCompare($0.relativePath, $1.relativePath) == .orderedAscending }
    }

    private static func searchWorkspace(
        rootPath: String,
        query: String,
        mode: String,
        maxResults: Int
    ) -> [DaemonSearchMatch] {
        let lowerQuery = query.lowercased()
        let tree = enumerateWorkspaceTree(rootPath: rootPath, maxEntries: 4000)
        let rootURL = URL(fileURLWithPath: rootPath, isDirectory: true)
        var results: [DaemonSearchMatch] = []

        for entry in tree where !entry.isDirectory {
            if results.count >= maxResults { break }
            if mode == "path" || mode == "both", entry.relativePath.lowercased().contains(lowerQuery) {
                results.append(DaemonSearchMatch(relativePath: entry.relativePath, lineNumber: nil, preview: entry.relativePath))
                if mode == "path" || results.count >= maxResults { continue }
            }
            if mode == "content" || mode == "both", entry.sizeBytes <= 512 * 1024 {
                let fileURL = rootURL.appendingPathComponent(entry.relativePath)
                guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
                let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
                for (index, line) in lines.enumerated() {
                    if line.lowercased().contains(lowerQuery) {
                        let snippet = String(line.trimmingCharacters(in: .whitespaces).prefix(200))
                        results.append(
                            DaemonSearchMatch(
                                relativePath: entry.relativePath,
                                lineNumber: index + 1,
                                preview: snippet
                            )
                        )
                        if results.count >= maxResults { break }
                    }
                }
            }
        }
        return results
    }

    private static func renderPromptExport(workspace: WorkspaceState, format: String) -> DaemonPromptExportResponse {
        let rootURL = workspace.rootPaths.first.map { URL(fileURLWithPath: $0, isDirectory: true).resolvingSymlinksInPath().standardizedFileURL }
        var sections: [String] = []
        var fileCount = 0

        if !workspace.promptText.isEmpty {
            if format == "markdown" {
                sections.append("## Prompt\n\n\(workspace.promptText)")
            } else {
                sections.append("<user_instructions>\n\(workspace.promptText)\n</user_instructions>")
            }
        }

        for rawPath in workspace.selectedPaths {
            guard let rootURL else { continue }
            let targetURL = PlatformPath.isAbsoluteNativePath(rawPath)
                ? URL(fileURLWithPath: rawPath).resolvingSymlinksInPath().standardizedFileURL
                : rootURL.appendingPathComponent(rawPath).resolvingSymlinksInPath().standardizedFileURL
            let rootPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
            guard targetURL.path.hasPrefix(rootPrefix), let content = try? String(contentsOf: targetURL, encoding: .utf8) else { continue }
            let rel = String(targetURL.path.dropFirst(rootPrefix.count))
            fileCount += 1
            if format == "markdown" {
                sections.append("### `\(rel)`\n\n```\n\(content)\n```")
            } else {
                sections.append("<file path=\"\(rel)\">\n\(content)\n</file>")
            }
        }

        let rendered = sections.joined(separator: "\n\n")
        let tokens = max(rendered.isEmpty ? 0 : 1, (rendered.utf8.count + 3) / 4)
        return DaemonPromptExportResponse(
            format: format,
            selectedFileCount: fileCount,
            totalEstimatedTokens: tokens,
            renderedText: rendered
        )
    }

    private static func readGitStatus(rootPath: String) -> DaemonVCSStatusResponse {
        let process = Process()
        let pathEnv = ProcessInfo.processInfo.environment["PATH"] ?? ""
        #if os(Windows)
            let gitBinaryName = "git.exe"
            let fallbackGitPath = #"C:\Program Files\Git\cmd\git.exe"#
        #else
            let gitBinaryName = "git"
            let fallbackGitPath = "/usr/bin/git"
        #endif
        let gitPath = PlatformEnvironment.splitPathVariable(pathEnv)
            .map { URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent(gitBinaryName).path }
            .first(where: { FileManager.default.isExecutableFile(atPath: $0) }) ?? fallbackGitPath
        process.executableURL = URL(fileURLWithPath: gitPath)
        process.arguments = ["-C", rootPath, "status", "--porcelain=v1", "-b"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0,
                  let text = String(data: data, encoding: .utf8)
            else {
                return DaemonVCSStatusResponse(isGitRepo: false, branch: nil, clean: true, entries: [])
            }
            var branch: String?
            var entries: [DaemonVCSStatusEntry] = []
            for line in text.split(separator: "\n") {
                if line.hasPrefix("## ") {
                    let header = String(line.dropFirst(3))
                    branch = header.components(separatedBy: "...").first?.trimmingCharacters(in: .whitespaces)
                } else if line.count >= 4 {
                    let status = String(line.prefix(2)).trimmingCharacters(in: .whitespaces)
                    let path = String(line.dropFirst(3))
                    entries.append(DaemonVCSStatusEntry(status: status.isEmpty ? "M" : status, path: path))
                }
            }
            return DaemonVCSStatusResponse(isGitRepo: true, branch: branch, clean: entries.isEmpty, entries: entries)
        } catch {
            return DaemonVCSStatusResponse(isGitRepo: false, branch: nil, clean: true, entries: [])
        }
    }
}

public enum RepoPromptDaemonClient {
    public static func send(
        _ request: DaemonRPCRequest,
        to endpoint: PlatformIPCEndpoint,
        timeoutMilliseconds: UInt32 = 2000
    ) async throws -> DaemonRPCResponse {
        let stream = try PlatformIPCClient.connect(to: endpoint, timeoutMilliseconds: timeoutMilliseconds)
        defer { stream.shutdownAndClose() }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var frame = try encoder.encode(request)
        frame.append(0x0A)
        try await stream.writeAll(frame)

        var buffer = Data()
        let newline: UInt8 = 0x0A
        while true {
            let chunk = try await stream.readChunk(maxBytes: 65536)
            if chunk.isEmpty {
                throw DaemonHostError.invalidFrame
            }
            buffer.append(chunk)
            if let idx = buffer.firstIndex(of: newline) {
                let line = Data(buffer[..<idx])
                return try JSONDecoder().decode(DaemonRPCResponse.self, from: line)
            }
            if buffer.count > DaemonProtocolConstants.maxFrameBytes {
                throw DaemonHostError.invalidFrame
            }
        }
    }

    public static func hello(
        endpoint: PlatformIPCEndpoint,
        token: DaemonLaunchToken,
        clientProtocolVersion: Int = DaemonProtocolConstants.protocolVersion
    ) async throws -> DaemonHelloResponse {
        let response = try await send(
            DaemonRPCRequest(
                method: "daemon.hello",
                token: token.rawValue,
                params: ["clientProtocolVersion": .int(clientProtocolVersion)]
            ),
            to: endpoint
        )
        guard response.ok, let result = response.result else {
            throw DaemonHostError.remoteError(
                code: response.error?.code ?? "unknown",
                message: response.error?.message ?? "daemon.hello failed"
            )
        }
        return try result.decode(DaemonHelloResponse.self)
    }

    public static func requestRestartForUpgrade(
        endpoint: PlatformIPCEndpoint,
        token: DaemonLaunchToken,
        force: Bool = false
    ) async throws -> DaemonRestartResponse {
        let response = try await send(
            DaemonRPCRequest(
                method: "daemon.restart_for_upgrade",
                token: token.rawValue,
                params: ["force": .bool(force)]
            ),
            to: endpoint
        )
        guard response.ok, let result = response.result else {
            throw DaemonHostError.remoteError(
                code: response.error?.code ?? "unknown",
                message: response.error?.message ?? "daemon.restart_for_upgrade failed"
            )
        }
        return try result.decode(DaemonRestartResponse.self)
    }
}
