import Foundation
import Logging
import RepoPromptAIContracts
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
    public let stateDirectory: URL?
    public let useSystemKeychainByDefault: Bool
    public let drainTimeout: Duration
    public let walCheckpointHandler: (@Sendable () async -> Bool)?
    public let maxInFlightOrdinaryRPCs: Int
    public let eventRingCapacity: Int
    public let subscriberQueueCapacity: Int
    package let rpcInterceptor: (@Sendable (DaemonRPCRequest) async -> Void)?
    package let secureStringStore: (any SecurePlainStringStoring & Sendable)?
    package let sessionCatalogOverride: SessionCatalogStore?
    package let allowsProviderProcessLaunchForTesting: Bool
    package let providerExecutableOverrides: [String: String]
    package let interactionTimeoutSeconds: Double

    public init(
        endpoint: PlatformIPCEndpoint,
        tokenFileURL: URL,
        token: DaemonLaunchToken,
        profile: String = "default",
        buildVersion: String = "0.0.0-dev",
        stateDirectory: URL? = nil,
        useSystemKeychainByDefault: Bool = false,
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
        self.stateDirectory = stateDirectory
        self.useSystemKeychainByDefault = useSystemKeychainByDefault
        self.drainTimeout = drainTimeout
        self.walCheckpointHandler = walCheckpointHandler
        self.maxInFlightOrdinaryRPCs = max(1, maxInFlightOrdinaryRPCs)
        self.eventRingCapacity = max(1, eventRingCapacity)
        self.subscriberQueueCapacity = max(1, subscriberQueueCapacity)
        rpcInterceptor = nil
        secureStringStore = nil
        sessionCatalogOverride = nil
        allowsProviderProcessLaunchForTesting = false
        providerExecutableOverrides = [:]
        interactionTimeoutSeconds = 60
    }

    package init(
        endpoint: PlatformIPCEndpoint,
        tokenFileURL: URL,
        token: DaemonLaunchToken,
        profile: String = "default",
        buildVersion: String = "0.0.0-dev",
        stateDirectory: URL? = nil,
        useSystemKeychainByDefault: Bool = false,
        drainTimeout: Duration = .seconds(5),
        walCheckpointHandler: (@Sendable () async -> Bool)? = nil,
        maxInFlightOrdinaryRPCs: Int = DaemonProtocolConstants.defaultMaxInFlightOrdinaryRPCs,
        eventRingCapacity: Int = DaemonProtocolConstants.defaultEventRingCapacity,
        subscriberQueueCapacity: Int = DaemonProtocolConstants.defaultSubscriberQueueCapacity,
        rpcInterceptor: (@Sendable (DaemonRPCRequest) async -> Void)? = nil,
        secureStringStore: (any SecurePlainStringStoring & Sendable)? = nil,
        sessionCatalogOverride: SessionCatalogStore? = nil,
        allowsProviderProcessLaunchForTesting: Bool = false,
        providerExecutableOverrides: [String: String] = [:],
        interactionTimeoutSeconds: Double = 60
    ) {
        self.endpoint = endpoint
        self.tokenFileURL = tokenFileURL
        self.token = token
        self.profile = profile
        self.buildVersion = buildVersion
        self.stateDirectory = stateDirectory
        self.useSystemKeychainByDefault = useSystemKeychainByDefault
        self.drainTimeout = drainTimeout
        self.walCheckpointHandler = walCheckpointHandler
        self.maxInFlightOrdinaryRPCs = max(1, maxInFlightOrdinaryRPCs)
        self.eventRingCapacity = max(1, eventRingCapacity)
        self.subscriberQueueCapacity = max(1, subscriberQueueCapacity)
        self.rpcInterceptor = rpcInterceptor
        self.secureStringStore = secureStringStore
        self.sessionCatalogOverride = sessionCatalogOverride
        self.allowsProviderProcessLaunchForTesting = allowsProviderProcessLaunchForTesting
        self.providerExecutableOverrides = providerExecutableOverrides
        self.interactionTimeoutSeconds = interactionTimeoutSeconds
    }

    package var resolvedStateDirectory: URL {
        if let stateDirectory {
            return stateDirectory
        }
        let sanitizedProfile = profile.trimmingCharacters(in: .whitespacesAndNewlines)
        let folder = sanitizedProfile.isEmpty ? "daemon-state-default" : "daemon-state-\(sanitizedProfile)"
        return tokenFileURL
            .deletingLastPathComponent()
            .appendingPathComponent(folder, isDirectory: true)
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
/// bearer token auth, serves concurrent desktop/CLI control clients over framed NDJSON v2,
/// delegates all workspace/search/selection/CodeMap/VCS/settings/permissions/credentials/overseer/MCP
/// operations to `DaemonEngineContainer` and live provider sessions to
/// `DaemonAgentExecutionCoordinator`, and coordinates graceful drain + reader-safe SQLite WAL
/// checkpoint on upgrade handoff or OS signals.
public actor RepoPromptDaemonHost {
    public let configuration: DaemonHostConfiguration
    public let eventHub: DaemonEventHub
    public let interactionCoordinator: DaemonInteractionCoordinator
    package let engine: DaemonEngineContainer
    package let agentCoordinator: DaemonAgentExecutionCoordinator

    private let logger: Logger
    private let server: NativePlatformIPCServer
    private let tokenStore: DaemonTokenFileStore
    private let explicitProviderCatalog: DaemonProviderCatalog?
    private let activeRunsState = PlatformLockedState<Set<String>>(initialState: [])
    private var isStarted = false
    private var isStopping = false
    private var hasStopped = false
    private var stopWaiters: [CheckedContinuation<Void, Never>] = []
    private var activeStreams: [UUID: any PlatformIPCStream] = [:]

    public init(
        configuration: DaemonHostConfiguration,
        providerCatalog: DaemonProviderCatalog? = nil,
        logger: Logger = Logger(label: "com.repoprompt.ce.daemon")
    ) {
        self.configuration = configuration
        explicitProviderCatalog = providerCatalog
        self.logger = logger
        let hub = DaemonEventHub(
            ringCapacity: configuration.eventRingCapacity,
            subscriberQueueCapacity: configuration.subscriberQueueCapacity
        )
        let interactions = DaemonInteractionCoordinator()
        eventHub = hub
        interactionCoordinator = interactions
        server = NativePlatformIPCServer(endpoint: configuration.endpoint)
        tokenStore = DaemonTokenFileStore(
            tokenFileURL: configuration.tokenFileURL,
            token: configuration.token
        )

        let engineContainer = DaemonEngineContainer(
            stateDirectory: configuration.resolvedStateDirectory,
            profile: configuration.profile,
            eventHub: hub,
            secureStringStore: configuration.secureStringStore,
            sessionCatalogOverride: configuration.sessionCatalogOverride,
            useSystemKeychainByDefault: configuration.useSystemKeychainByDefault,
            logger: logger
        )
        engine = engineContainer

        let runState = activeRunsState
        agentCoordinator = DaemonAgentExecutionCoordinator(
            engine: engineContainer,
            eventHub: hub,
            interactionCoordinator: interactions,
            configuration: DaemonAgentExecutionCoordinator.Configuration(
                buildVersion: configuration.buildVersion,
                allowsProviderProcessLaunchForTesting: configuration.allowsProviderProcessLaunchForTesting,
                providerExecutableOverrides: configuration.providerExecutableOverrides,
                interactionTimeoutSeconds: configuration.interactionTimeoutSeconds,
                suppressPiDeterminismFlags: configuration.providerExecutableOverrides["pi"] != nil
            ),
            onActiveRunStart: { runID in
                runState.withLock { _ = $0.insert(runID) }
            },
            onActiveRunFinish: { runID in
                runState.withLock { _ = $0.remove(runID) }
            },
            logger: logger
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
        activeRunsState.withLock(\.count)
    }

    public func registerActiveRun(id: String) {
        activeRunsState.withLock { _ = $0.insert(id) }
    }

    public func finishActiveRun(id: String) {
        activeRunsState.withLock { _ = $0.remove(id) }
    }

    public func start() async throws {
        guard !isStarted else { return }
        await agentCoordinator.loadPersistedSessions()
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
        while activeRunCount > 0, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(25))
        }

        await interactionCoordinator.cancelAll(reason: "daemon_shutdown", eventHub: eventHub)
        await agentCoordinator.shutdownAll()
        await engine.stopWatchers()

        var walOK = true
        if checkpointWAL {
            let engineWAL = await engine.checkpointWAL(truncate: true)
            let externalWAL: Bool = if let handler = configuration.walCheckpointHandler {
                await handler()
            } else {
                true
            }
            walOK = engineWAL && externalWAL
        }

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

    private func resolvedProviderCatalog() async -> DaemonProviderCatalog {
        if let explicitProviderCatalog {
            return explicitProviderCatalog
        }
        return await engine.makeProviderCatalog()
    }

    private func buildHelloResponse(negotiatedProtocolVersion: Int) async -> DaemonHelloResponse {
        let catalog = await resolvedProviderCatalog()
        return DaemonHelloResponse(
            protocolVersion: negotiatedProtocolVersion,
            daemonBuildVersion: configuration.buildVersion,
            pid: ProcessInfo.processInfo.processIdentifier,
            profile: configuration.profile,
            platform: Self.currentPlatformIdentifier(),
            activeRunCount: activeRunCount,
            capabilities: [
                "daemon.hello",
                "daemon.ping",
                "daemon.status",
                "daemon.restart_for_upgrade",
                "events.subscribe",
                "interaction_response",
                "providers.status",
                "providers.refresh",
                "workspace.list",
                "workspace.open",
                "workspace.create",
                "workspace.delete",
                "workspace.switch",
                "workspace.add_root",
                "workspace.remove_root",
                "workspace.reorder_roots",
                "workspace.set_color",
                "workspace.tree",
                "workspace.search",
                "workspace.read_file",
                "selection.get",
                "selection.set",
                "selection.toggle",
                "selection.set_mode",
                "selection.set_slices",
                "selection.clear_slices",
                "selection.clear",
                "selection.metrics",
                "codemap.status",
                "codemap.pause",
                "codemap.resume",
                "codemap.retry",
                "codemap.get_structure",
                "prompt.get",
                "prompt.set",
                "prompt.export",
                "vcs.status",
                "vcs.branches",
                "vcs.switch_branch",
                "vcs.diff",
                "vcs.worktrees.list",
                "vcs.worktrees.create",
                "agent.list_sessions",
                "agent.create_session",
                "agent.get_session",
                "agent.send_message",
                "agent.stop_session",
                "agent.compact_session",
                "agent.commands.list",
                "agent.set_permission_level",
                "oracle.send",
                "overseer.list_links",
                "overseer.create_link",
                "overseer.revoke_link",
                "overseer.snooze",
                "overseer.wake_now",
                "overseer.status",
                "settings.get",
                "settings.update",
                "permissions.get_all",
                "permissions.set_provider",
                "permissions.reset_all",
                "credentials.status",
                "credentials.set",
                "credentials.delete",
                "mcp.status",
                "mcp.start",
                "mcp.stop",
                "mcp.tools.list",
                "mcp.tools.set_policy"
            ],
            providers: catalog.currentSnapshot(),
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
                onDisconnect: { [weak self] _ in
                    guard let self else { return }
                    let remaining = await eventHub.subscriberCount
                    await interactionCoordinator.handleSubscriberCountChanged(
                        activeSubscribers: remaining,
                        eventHub: eventHub
                    )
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

    // MARK: - RPC Dispatch (Real Engine Cutover)

    private func dispatch(_ request: DaemonRPCRequest) async -> (DaemonRPCResponse, Bool) {
        do {
            return try await dispatchThrowing(request)
        } catch let error as DaemonEngineError {
            return (Self.mapEngineError(error, requestID: request.id), false)
        } catch {
            return (
                .failure(
                    id: request.id,
                    code: "internal_error",
                    message: error.localizedDescription
                ),
                false
            )
        }
    }

    private func dispatchThrowing(_ request: DaemonRPCRequest) async throws -> (DaemonRPCResponse, Bool) {
        let params = request.params

        switch request.method {
        // MARK: Daemon Lifecycle

        case "daemon.hello":
            let requestedVersion = params?["clientProtocolVersion"]?.intValue ?? 1
            let negotiatedVersion = min(
                max(requestedVersion, DaemonProtocolConstants.minimumCompatibleProtocolVersion),
                DaemonProtocolConstants.protocolVersion
            )
            let hello = await buildHelloResponse(negotiatedProtocolVersion: negotiatedVersion)
            let value = try DaemonJSONValue.fromEncodable(hello)
            return (.success(id: request.id, result: value), false)

        case "daemon.ping":
            return (
                .success(
                    id: request.id,
                    result: .object([
                        "pong": .bool(true),
                        "pid": .int(Int(ProcessInfo.processInfo.processIdentifier)),
                        "activeRunCount": .int(activeRunCount)
                    ])
                ),
                false
            )

        case "daemon.status":
            let summaries = await engine.listWorkspaces()
            let activeID = await engine.activeWorkspaceIdentifier()
            let encodedWorkspaces = (try? DaemonJSONValue.fromEncodable(summaries)) ?? .array([])
            return (
                .success(
                    id: request.id,
                    result: .object([
                        "protocolVersion": .int(DaemonProtocolConstants.protocolVersion),
                        "daemonBuildVersion": .string(configuration.buildVersion),
                        "profile": .string(configuration.profile),
                        "activeRunCount": .int(activeRunCount),
                        "activeWorkspaceID": activeID.map(DaemonJSONValue.string) ?? .null,
                        "workspaces": encodedWorkspaces
                    ])
                ),
                false
            )

        case "daemon.restart_for_upgrade":
            let force = params?["force"]?.boolValue ?? false
            if activeRunCount > 0, !force {
                let response = DaemonRestartResponse(
                    accepted: false,
                    reason: "active_runs_in_progress",
                    activeRunCount: activeRunCount,
                    walCheckpointed: false
                )
                let encoded = (try? DaemonJSONValue.fromEncodable(response)) ?? .null
                return (.success(id: request.id, result: encoded), false)
            }
            let engineWAL = await engine.checkpointWAL(truncate: true)
            let externalWAL: Bool = if let handler = configuration.walCheckpointHandler {
                await handler()
            } else {
                true
            }
            let response = DaemonRestartResponse(
                accepted: true,
                reason: nil,
                activeRunCount: activeRunCount,
                walCheckpointed: engineWAL && externalWAL
            )
            let encoded = (try? DaemonJSONValue.fromEncodable(response)) ?? .null
            return (.success(id: request.id, result: encoded), true)

        // MARK: Providers

        case "providers.status":
            let catalog = await resolvedProviderCatalog()
            let providers = catalog.currentSnapshot()
            let encoded = (try? DaemonJSONValue.fromEncodable(providers)) ?? .array([])
            return (.success(id: request.id, result: .object(["providers": encoded])), false)

        case "providers.refresh":
            let catalog = await resolvedProviderCatalog()
            let providers = await agentCoordinator.refreshProviders(catalog: catalog)
            let encoded = (try? DaemonJSONValue.fromEncodable(providers)) ?? .array([])
            return (.success(id: request.id, result: .object(["providers": encoded])), false)

        // MARK: Workspaces & Filesystem

        case "workspace.open":
            guard let rootPath = params?["path"]?.stringValue, !rootPath.isEmpty else {
                throw DaemonEngineError.invalidParams("Missing 'path' parameter.")
            }
            let summary = try await engine.openWorkspace(
                path: rootPath,
                name: params?["name"]?.stringValue,
                explicitID: params?["id"]?.stringValue
            )
            let encoded = try DaemonJSONValue.fromEncodable(summary)
            return (.success(id: request.id, result: encoded), false)

        case "workspace.create":
            guard let name = params?["name"]?.stringValue else {
                throw DaemonEngineError.invalidParams("Missing 'name' parameter.")
            }
            let rootPaths = params?["rootPaths"]?.arrayValue?.compactMap(\.stringValue)
                ?? (params?["path"]?.stringValue.map { [$0] } ?? [])
            let summary = try await engine.createWorkspace(
                name: name,
                rootPaths: rootPaths,
                colorID: params?["colorId"]?.stringValue
            )
            let encoded = try DaemonJSONValue.fromEncodable(summary)
            return (.success(id: request.id, result: encoded), false)

        case "workspace.switch":
            guard let workspaceId = params?["workspaceId"]?.stringValue, !workspaceId.isEmpty else {
                throw DaemonEngineError.invalidParams("Missing 'workspaceId' parameter.")
            }
            let summary = try await engine.switchWorkspace(workspaceID: workspaceId)
            let encoded = try DaemonJSONValue.fromEncodable(summary)
            return (.success(id: request.id, result: encoded), false)

        case "workspace.delete":
            guard let workspaceId = params?["workspaceId"]?.stringValue, !workspaceId.isEmpty else {
                throw DaemonEngineError.invalidParams("Missing 'workspaceId' parameter.")
            }
            try await engine.deleteWorkspace(workspaceID: workspaceId)
            return (.success(id: request.id, result: .object(["deleted": .bool(true), "workspaceId": .string(workspaceId)])), false)

        case "workspace.add_root":
            guard let path = params?["path"]?.stringValue, !path.isEmpty else {
                throw DaemonEngineError.invalidParams("Missing 'path' parameter.")
            }
            let summary = try await engine.addWorkspaceRoot(workspaceID: params?["workspaceId"]?.stringValue, path: path)
            let encoded = try DaemonJSONValue.fromEncodable(summary)
            return (.success(id: request.id, result: encoded), false)

        case "workspace.remove_root":
            guard let path = params?["path"]?.stringValue, !path.isEmpty else {
                throw DaemonEngineError.invalidParams("Missing 'path' parameter.")
            }
            let summary = try await engine.removeWorkspaceRoot(workspaceID: params?["workspaceId"]?.stringValue, path: path)
            let encoded = try DaemonJSONValue.fromEncodable(summary)
            return (.success(id: request.id, result: encoded), false)

        case "workspace.reorder_roots":
            let roots = params?["rootPaths"]?.arrayValue?.compactMap(\.stringValue) ?? []
            let summary = try await engine.reorderWorkspaceRoots(workspaceID: params?["workspaceId"]?.stringValue, rootPaths: roots)
            let encoded = try DaemonJSONValue.fromEncodable(summary)
            return (.success(id: request.id, result: encoded), false)

        case "workspace.set_color":
            let payload = try await engine.setWorkspaceColor(
                workspaceID: params?["workspaceId"]?.stringValue,
                colorID: params?["colorId"]?.stringValue
            )
            return (.success(id: request.id, result: payload), false)

        case "workspace.list":
            let summaries = await engine.listWorkspaces()
            let encoded = try DaemonJSONValue.fromEncodable(summaries)
            return (.success(id: request.id, result: .object(["workspaces": encoded])), false)

        case "workspace.tree":
            let maxEntries = params?["maxEntries"]?.intValue ?? 2000
            let tree = try await engine.workspaceTree(
                workspaceID: params?["workspaceId"]?.stringValue,
                rootOverride: params?["rootPath"]?.stringValue,
                maxEntries: maxEntries
            )
            let encoded = try DaemonJSONValue.fromEncodable(tree.entries)
            return (.success(id: request.id, result: .object(["rootPath": .string(tree.rootPath), "entries": encoded])), false)

        case "workspace.search":
            guard let query = params?["query"]?.stringValue, !query.isEmpty else {
                throw DaemonEngineError.invalidParams("Missing 'query' parameter.")
            }
            let matches = try await engine.searchWorkspace(
                workspaceID: params?["workspaceId"]?.stringValue,
                query: query,
                mode: params?["mode"]?.stringValue ?? "both",
                isRegex: params?["regex"]?.boolValue ?? false,
                caseSensitive: params?["caseSensitive"]?.boolValue ?? false,
                globFilter: params?["glob"]?.stringValue,
                maxResults: params?["maxResults"]?.intValue ?? 100
            )
            let encoded = try DaemonJSONValue.fromEncodable(matches)
            return (.success(id: request.id, result: .object(["matches": encoded])), false)

        case "workspace.read_file":
            guard let rawPath = params?["path"]?.stringValue, !rawPath.isEmpty else {
                throw DaemonEngineError.invalidParams("Missing 'path' parameter.")
            }
            let file = try await engine.readFile(
                workspaceID: params?["workspaceId"]?.stringValue,
                rawPath: rawPath,
                startLine: params?["startLine"]?.intValue,
                lineCount: params?["lineCount"]?.intValue
            )
            return (
                .success(
                    id: request.id,
                    result: .object([
                        "path": .string(file.path),
                        "content": .string(file.content),
                        "totalLines": .int(file.totalLines),
                        "tokens": .int(file.tokens)
                    ])
                ),
                false
            )

        // MARK: Selection, Slices & Metrics

        case "selection.get":
            let result = try await engine.getSelection(workspaceID: params?["workspaceId"]?.stringValue)
            return (.success(id: request.id, result: result), false)

        case "selection.set":
            let paths = params?["paths"]?.arrayValue?.compactMap(\.stringValue) ?? []
            let mode = params?["mode"]?.stringValue.flatMap(DaemonSelectionMode.init(rawValue:)) ?? .full
            let result = try await engine.setSelection(
                workspaceID: params?["workspaceId"]?.stringValue,
                paths: paths,
                mode: mode
            )
            return (.success(id: request.id, result: result), false)

        case "selection.toggle":
            guard let path = params?["path"]?.stringValue, !path.isEmpty else {
                throw DaemonEngineError.invalidParams("Missing 'path' parameter.")
            }
            let mode = params?["mode"]?.stringValue.flatMap(DaemonSelectionMode.init(rawValue:)) ?? .full
            let result = try await engine.toggleSelection(
                workspaceID: params?["workspaceId"]?.stringValue,
                path: path,
                mode: mode
            )
            return (.success(id: request.id, result: result), false)

        case "selection.set_mode":
            guard let path = params?["path"]?.stringValue, !path.isEmpty,
                  let modeRaw = params?["mode"]?.stringValue,
                  let mode = DaemonSelectionMode(rawValue: modeRaw)
            else {
                throw DaemonEngineError.invalidParams("Valid 'path' and 'mode' (full|slice|codemap|auto_map) required.")
            }
            let result = try await engine.setSelectionMode(
                workspaceID: params?["workspaceId"]?.stringValue,
                path: path,
                mode: mode
            )
            return (.success(id: request.id, result: result), false)

        case "selection.set_slices":
            guard let path = params?["path"]?.stringValue, !path.isEmpty else {
                throw DaemonEngineError.invalidParams("Missing 'path' parameter.")
            }
            let rawSlices = params?["slices"]?.arrayValue ?? []
            let slices: [DaemonLineSlice] = rawSlices.compactMap { item in
                guard let obj = item.objectValue,
                      let start = obj["startLine"]?.intValue,
                      let end = obj["endLine"]?.intValue
                else { return nil }
                return DaemonLineSlice(startLine: start, endLine: end)
            }
            let result = try await engine.setSelectionSlices(
                workspaceID: params?["workspaceId"]?.stringValue,
                path: path,
                slices: slices
            )
            return (.success(id: request.id, result: result), false)

        case "selection.clear_slices":
            let result = try await engine.clearSelectionSlices(
                workspaceID: params?["workspaceId"]?.stringValue,
                path: params?["path"]?.stringValue
            )
            return (.success(id: request.id, result: result), false)

        case "selection.clear":
            let result = try await engine.clearSelection(workspaceID: params?["workspaceId"]?.stringValue)
            return (.success(id: request.id, result: result), false)

        case "selection.metrics":
            let result = try await engine.selectionMetrics(workspaceID: params?["workspaceId"]?.stringValue)
            return (.success(id: request.id, result: result), false)

        // MARK: CodeMap

        case "codemap.status":
            let result = try await engine.codeMapStatus(workspaceID: params?["workspaceId"]?.stringValue)
            return (.success(id: request.id, result: result), false)

        case "codemap.pause":
            let result = try await engine.setCodeMapPaused(workspaceID: params?["workspaceId"]?.stringValue, paused: true)
            return (.success(id: request.id, result: result), false)

        case "codemap.resume":
            let result = try await engine.setCodeMapPaused(workspaceID: params?["workspaceId"]?.stringValue, paused: false)
            return (.success(id: request.id, result: result), false)

        case "codemap.retry":
            let result = try await engine.retryCodeMap(workspaceID: params?["workspaceId"]?.stringValue)
            return (.success(id: request.id, result: result), false)

        case "codemap.get_structure":
            let explicitPaths = params?["paths"]?.arrayValue?.compactMap(\.stringValue)
                ?? params?["path"]?.stringValue.map { [$0] }
            let result = try await engine.codeMapStructure(
                workspaceID: params?["workspaceId"]?.stringValue,
                paths: explicitPaths
            )
            return (.success(id: request.id, result: result), false)

        // MARK: Prompt & Export

        case "prompt.get":
            let result = try await engine.getPrompt(workspaceID: params?["workspaceId"]?.stringValue)
            return (.success(id: request.id, result: result), false)

        case "prompt.set":
            let result = try await engine.setPrompt(
                workspaceID: params?["workspaceId"]?.stringValue,
                text: params?["text"]?.stringValue ?? ""
            )
            return (.success(id: request.id, result: result), false)

        case "prompt.export":
            let exported = try await engine.exportPrompt(
                workspaceID: params?["workspaceId"]?.stringValue,
                format: params?["format"]?.stringValue ?? "xml",
                includeFileTree: params?["includeFileTree"]?.boolValue ?? false,
                includeCodemap: params?["includeCodemap"]?.boolValue ?? false,
                includeGitDiff: params?["includeGitDiff"]?.boolValue ?? false
            )
            let encoded = try DaemonJSONValue.fromEncodable(exported)
            return (.success(id: request.id, result: encoded), false)

        // MARK: VCS / Git

        case "vcs.status":
            let result = try await engine.vcsStatus(
                workspaceID: params?["workspaceId"]?.stringValue,
                rootPathOverride: params?["rootPath"]?.stringValue
            )
            return (.success(id: request.id, result: result), false)

        case "vcs.branches":
            let result = try await engine.vcsBranches(
                workspaceID: params?["workspaceId"]?.stringValue,
                rootPathOverride: params?["rootPath"]?.stringValue
            )
            return (.success(id: request.id, result: result), false)

        case "vcs.switch_branch":
            guard let branch = params?["branch"]?.stringValue, !branch.isEmpty else {
                throw DaemonEngineError.invalidParams("Missing 'branch' parameter.")
            }
            let result = try await engine.vcsSwitchBranch(
                workspaceID: params?["workspaceId"]?.stringValue,
                branch: branch,
                create: params?["create"]?.boolValue ?? false,
                rootPathOverride: params?["rootPath"]?.stringValue
            )
            return (.success(id: request.id, result: result), false)

        case "vcs.diff":
            let diff = try await engine.vcsDiff(
                workspaceID: params?["workspaceId"]?.stringValue,
                scope: params?["scope"]?.stringValue ?? "all",
                compareRef: params?["compareRef"]?.stringValue,
                staged: params?["staged"]?.boolValue ?? false,
                rootPathOverride: params?["rootPath"]?.stringValue
            )
            return (.success(id: request.id, result: .object(["rootPath": .string(diff.rootPath), "diff": .string(diff.diff)])), false)

        case "vcs.worktrees.list":
            let result = try await engine.vcsListWorktrees(
                workspaceID: params?["workspaceId"]?.stringValue,
                rootPathOverride: params?["rootPath"]?.stringValue
            )
            return (.success(id: request.id, result: result), false)

        case "vcs.worktrees.create":
            guard let path = params?["path"]?.stringValue, !path.isEmpty,
                  let branch = params?["branch"]?.stringValue, !branch.isEmpty
            else {
                throw DaemonEngineError.invalidParams("Parameters 'path' and 'branch' are required.")
            }
            let result = try await engine.vcsCreateWorktree(
                workspaceID: params?["workspaceId"]?.stringValue,
                path: path,
                branch: branch,
                baseRef: params?["baseRef"]?.stringValue,
                rootPathOverride: params?["rootPath"]?.stringValue
            )
            return (.success(id: request.id, result: result), false)

        // MARK: Agent Mode & Oracle

        case "agent.list_sessions":
            let list = await agentCoordinator.listSessions()
            let encoded = try DaemonJSONValue.fromEncodable(list)
            return (.success(id: request.id, result: .object(["sessions": encoded])), false)

        case "agent.create_session":
            var claudeVariant: ClaudeCodeRuntimeVariant?
            if let rawVariant = params?["claudeVariant"]?.stringValue {
                guard let parsed = ClaudeCodeRuntimeVariant(rawValue: rawVariant) else {
                    return (
                        .failure(
                            id: request.id,
                            code: "invalid_params",
                            message: "Invalid claudeVariant: \(rawVariant). Expected one of: standard, glm, kimi, customCompatible."
                        ),
                        false
                    )
                }
                claudeVariant = parsed
            }
            let detail = await agentCoordinator.createSession(
                providerId: params?["providerId"]?.stringValue ?? "codex",
                title: params?["title"]?.stringValue,
                workspaceId: params?["workspaceId"]?.stringValue,
                model: params?["model"]?.stringValue,
                thinkingLevel: params?["thinkingLevel"]?.stringValue,
                claudeVariant: claudeVariant
            )
            let encoded = try DaemonJSONValue.fromEncodable(detail)
            return (.success(id: request.id, result: encoded), false)

        case "agent.get_session":
            guard let sessionId = params?["sessionId"]?.stringValue,
                  let detail = await agentCoordinator.getSession(id: sessionId)
            else {
                return (.failure(id: request.id, code: "session_not_found", message: "Unknown agent session."), false)
            }
            let encoded = try DaemonJSONValue.fromEncodable(detail)
            return (.success(id: request.id, result: encoded), false)

        case "agent.send_message":
            guard let sessionId = params?["sessionId"]?.stringValue,
                  await agentCoordinator.hasSession(id: sessionId)
            else {
                return (.failure(id: request.id, code: "session_not_found", message: "Unknown agent session."), false)
            }
            guard let text = params?["text"]?.stringValue,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                throw DaemonEngineError.invalidParams("Message 'text' must be non-empty.")
            }
            let attachmentPaths = params?["attachments"]?.arrayValue?.compactMap(\.stringValue) ?? []
            let detail = try await agentCoordinator.sendMessage(
                sessionId: sessionId,
                text: text,
                model: params?["model"]?.stringValue,
                thinkingLevel: params?["thinkingLevel"]?.stringValue,
                attachmentPaths: attachmentPaths,
                steer: params?["steer"]?.boolValue ?? false
            )
            let encoded = try DaemonJSONValue.fromEncodable(detail)
            return (.success(id: request.id, result: encoded), false)

        case "agent.stop_session":
            guard let sessionId = params?["sessionId"]?.stringValue,
                  await agentCoordinator.hasSession(id: sessionId)
            else {
                return (.failure(id: request.id, code: "session_not_found", message: "Unknown agent session."), false)
            }
            let detail = try await agentCoordinator.stopSession(sessionId: sessionId)
            let encoded = try DaemonJSONValue.fromEncodable(detail)
            return (.success(id: request.id, result: encoded), false)

        case "agent.compact_session":
            guard let sessionId = params?["sessionId"]?.stringValue,
                  await agentCoordinator.hasSession(id: sessionId)
            else {
                return (.failure(id: request.id, code: "session_not_found", message: "Unknown agent session."), false)
            }
            let detail = try await agentCoordinator.compactSession(
                sessionId: sessionId,
                customInstructions: params?["instructions"]?.stringValue
            )
            let encoded = try DaemonJSONValue.fromEncodable(detail)
            return (.success(id: request.id, result: encoded), false)

        case "agent.commands.list":
            let result = await agentCoordinator.listCommands(sessionId: params?["sessionId"]?.stringValue)
            return (.success(id: request.id, result: result), false)

        case "agent.set_permission_level":
            guard let providerId = params?["providerId"]?.stringValue,
                  let level = params?["level"]?.stringValue
            else {
                throw DaemonEngineError.invalidParams("Parameters 'providerId' and 'level' are required.")
            }
            let permissions = try await engine.setProviderPermission(providerID: providerId, level: level)
            await agentCoordinator.handlePermissionLevelChanged(providerId: providerId, level: level)
            return (.success(id: request.id, result: .object(["permissions": permissions])), false)

        case "oracle.send":
            guard let providerId = params?["providerId"]?.stringValue,
                  let prompt = params?["prompt"]?.stringValue,
                  !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                throw DaemonEngineError.invalidParams("Parameters 'providerId' and non-empty 'prompt' are required.")
            }
            let result = try await agentCoordinator.sendOracleMessage(
                providerId: providerId,
                model: params?["model"]?.stringValue,
                prompt: prompt,
                systemPrompt: params?["systemPrompt"]?.stringValue ?? "You are a helpful engineering assistant.",
                laneId: params?["laneId"]?.stringValue
            )
            return (.success(id: request.id, result: result), false)

        // MARK: Overseer

        case "overseer.list_links":
            let links = await engine.listOverseerLinks()
            let encoded = try DaemonJSONValue.fromEncodable(links)
            return (.success(id: request.id, result: .object(["links": encoded])), false)

        case "overseer.create_link":
            guard let overseerId = params?["overseerSessionId"]?.stringValue,
                  let targetId = params?["targetSessionId"]?.stringValue,
                  overseerId != targetId,
                  await agentCoordinator.hasSession(id: overseerId),
                  await agentCoordinator.hasSession(id: targetId)
            else {
                throw DaemonEngineError.invalidParams("Valid distinct overseerSessionId and targetSessionId are required.")
            }
            let link = try await engine.createOverseerLink(overseerSessionId: overseerId, targetSessionId: targetId)
            let encoded = try DaemonJSONValue.fromEncodable(link)
            return (.success(id: request.id, result: encoded), false)

        case "overseer.revoke_link":
            guard let linkId = params?["linkId"]?.stringValue else {
                throw DaemonEngineError.invalidParams("Missing 'linkId' parameter.")
            }
            let revoked = try await engine.revokeOverseerLink(linkId: linkId)
            let encoded = try DaemonJSONValue.fromEncodable(revoked)
            return (.success(id: request.id, result: encoded), false)

        case "overseer.snooze":
            guard let sessionId = params?["sessionId"]?.stringValue, !sessionId.isEmpty else {
                throw DaemonEngineError.invalidParams("Missing 'sessionId' parameter.")
            }
            let seconds = Double(params?["durationSeconds"]?.intValue ?? 300)
            let result = await engine.snoozeOverseer(sessionId: sessionId, durationSeconds: seconds)
            return (.success(id: request.id, result: result), false)

        case "overseer.wake_now":
            guard let sessionId = params?["sessionId"]?.stringValue, !sessionId.isEmpty else {
                throw DaemonEngineError.invalidParams("Missing 'sessionId' parameter.")
            }
            let result = await engine.wakeOverseerNow(sessionId: sessionId)
            return (.success(id: request.id, result: result), false)

        case "overseer.status":
            let result = await engine.overseerStatus()
            return (.success(id: request.id, result: result), false)

        // MARK: Settings, Permissions & Credentials

        case "settings.get":
            let payload = await engine.getSettings()
            _ = await eventHub.publish(topic: "settings.updated", payload: payload)
            return (.success(id: request.id, result: payload), false)

        case "settings.update":
            let payload = await engine.updateSettings(params: params ?? [:])
            return (.success(id: request.id, result: payload), false)

        case "permissions.get_all":
            let perms = await engine.getAllPermissions()
            return (.success(id: request.id, result: .object(["permissions": perms])), false)

        case "permissions.set_provider":
            guard let providerId = params?["providerId"]?.stringValue,
                  let level = params?["level"]?.stringValue
            else {
                throw DaemonEngineError.invalidParams("Parameters 'providerId' and 'level' are required.")
            }
            let perms = try await engine.setProviderPermission(providerID: providerId, level: level)
            await agentCoordinator.handlePermissionLevelChanged(providerId: providerId, level: level)
            return (.success(id: request.id, result: .object(["permissions": perms])), false)

        case "permissions.reset_all":
            let perms = await engine.resetAllPermissions()
            await agentCoordinator.handlePermissionLevelChanged(providerId: "antigravity", level: "auto_edit")
            await agentCoordinator.handlePermissionLevelChanged(providerId: "pi", level: "mcpOnly")
            return (.success(id: request.id, result: .object(["permissions": perms])), false)

        case "credentials.status":
            let statuses = await engine.credentialStatuses()
            let encoded = try DaemonJSONValue.fromEncodable(statuses)
            return (.success(id: request.id, result: .object(["credentials": encoded])), false)

        case "credentials.set":
            guard let credId = params?["id"]?.stringValue,
                  let secret = params?["value"]?.stringValue
            else {
                throw DaemonEngineError.invalidParams("Valid credential id and non-empty value required.")
            }
            let statuses = try await engine.setCredential(id: credId, value: secret)
            let encoded = try DaemonJSONValue.fromEncodable(statuses)
            return (.success(id: request.id, result: .object(["credentials": encoded])), false)

        case "credentials.delete":
            guard let credId = params?["id"]?.stringValue else {
                throw DaemonEngineError.invalidParams("Unknown credential id.")
            }
            let statuses = try await engine.deleteCredential(id: credId)
            let encoded = try DaemonJSONValue.fromEncodable(statuses)
            return (.success(id: request.id, result: .object(["credentials": encoded])), false)

        // MARK: MCP Status & Control

        case "mcp.status":
            let status = await engine.mcpStatus(endpointDisplay: configuration.endpoint.displayString)
            return (.success(id: request.id, result: status), false)

        case "mcp.start":
            let status = await engine.setMCPRunning(true, endpointDisplay: configuration.endpoint.displayString)
            return (.success(id: request.id, result: status), false)

        case "mcp.stop":
            let status = await engine.setMCPRunning(false, endpointDisplay: configuration.endpoint.displayString)
            return (.success(id: request.id, result: status), false)

        case "mcp.tools.list":
            let tools = await engine.listMCPTools()
            return (.success(id: request.id, result: tools), false)

        case "mcp.tools.set_policy":
            guard let toolName = params?["toolName"]?.stringValue else {
                throw DaemonEngineError.invalidParams("Missing 'toolName' parameter.")
            }
            let entry = try await engine.setMCPToolPolicy(
                toolName: toolName,
                enabled: params?["enabled"]?.boolValue,
                policy: params?["policy"]?.stringValue
            )
            return (.success(id: request.id, result: entry), false)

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

    private static func mapEngineError(_ error: DaemonEngineError, requestID: String) -> DaemonRPCResponse {
        switch error {
        case let .invalidParams(msg):
            .failure(id: requestID, code: "invalid_params", message: msg)
        case .noWorkspace:
            .failure(id: requestID, code: "no_workspace", message: "No workspace is currently open.")
        case let .workspaceNotFound(id):
            .failure(id: requestID, code: "workspace_not_found", message: "Unknown workspace: \(id)")
        case let .accessDenied(msg):
            .failure(id: requestID, code: "access_denied", message: msg)
        case let .invalidRegex(msg):
            .failure(id: requestID, code: "invalid_regex", message: msg)
        case let .readFailed(msg):
            .failure(id: requestID, code: "read_failed", message: msg)
        case let .vcsFailed(msg):
            .failure(id: requestID, code: "vcs_failed", message: msg)
        case let .linkNotFound(id):
            .failure(id: requestID, code: "link_not_found", message: "Unknown overseer link: \(id)")
        case let .persistenceFailed(msg):
            .failure(id: requestID, code: "persistence_failed", message: msg)
        }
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
