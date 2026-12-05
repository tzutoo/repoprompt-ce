import Foundation
import Logging
import RepoPromptDomainRuntime
import RepoPromptPersistence
import RepoPromptPlatform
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

    public init(
        endpoint: PlatformIPCEndpoint,
        tokenFileURL: URL,
        token: DaemonLaunchToken,
        profile: String = "default",
        buildVersion: String = "0.0.0-dev",
        drainTimeout: Duration = .seconds(5),
        walCheckpointHandler: (@Sendable () async -> Bool)? = nil
    ) {
        self.endpoint = endpoint
        self.tokenFileURL = tokenFileURL
        self.token = token
        self.profile = profile
        self.buildVersion = buildVersion
        self.drainTimeout = drainTimeout
        self.walCheckpointHandler = walCheckpointHandler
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
        server = NativePlatformIPCServer(endpoint: configuration.endpoint)
        tokenStore = DaemonTokenFileStore(
            tokenFileURL: configuration.tokenFileURL,
            token: configuration.token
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
                await self?.handleConnection(stream)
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

    private func handleConnection(_ stream: any PlatformIPCStream) async {
        let connectionID = UUID()
        activeStreams[connectionID] = stream
        defer {
            activeStreams.removeValue(forKey: connectionID)
            stream.shutdownAndClose()
        }

        var buffer = Data()
        let newline: UInt8 = 0x0A
        while !Task.isCancelled, !isStopping {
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
                try? await writeResponse(resp, to: stream)
                break
            }

            while let newlineIndex = buffer.firstIndex(of: newline) {
                let lineData = Data(buffer[..<newlineIndex])
                buffer.removeSubrange(...newlineIndex)
                if lineData.isEmpty { continue }

                let (response, shouldShutdownAfterReply) = await processLine(lineData)
                try? await writeResponse(response, to: stream)
                if shouldShutdownAfterReply {
                    Task { await self.shutdown(checkpointWAL: true) }
                    return
                }
            }
        }
    }

    private func writeResponse(_ response: DaemonRPCResponse, to stream: any PlatformIPCStream) async throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var data = try encoder.encode(response)
        data.append(0x0A)
        try await stream.writeAll(data)
    }

    private func processLine(_ lineData: Data) async -> (DaemonRPCResponse, Bool) {
        let request: DaemonRPCRequest
        do {
            request = try JSONDecoder().decode(DaemonRPCRequest.self, from: lineData)
        } catch {
            return (
                DaemonRPCResponse.failure(
                    id: "decode",
                    code: "invalid_json",
                    message: "Malformed JSON-RPC request: \(error.localizedDescription)"
                ),
                false
            )
        }

        guard configuration.token.matches(request.token) else {
            return (
                DaemonRPCResponse.failure(
                    id: request.id,
                    code: "unauthorized",
                    message: "Missing or invalid daemon session bearer token."
                ),
                false
            )
        }

        return await dispatch(request)
    }

    private func dispatch(_ request: DaemonRPCRequest) async -> (DaemonRPCResponse, Bool) {
        switch request.method {
        case "daemon.hello":
            let hello = DaemonHelloResponse(
                protocolVersion: DaemonProtocolConstants.protocolVersion,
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
                    "providers.status",
                    "workspace.list",
                    "workspace.open",
                    "workspace.read_file",
                    "selection.get",
                    "selection.set",
                    "prompt.get",
                    "prompt.set"
                ],
                providers: providerCatalog.currentSnapshot()
            )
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

        case "workspace.read_file":
            guard let filePath = request.params?["path"]?.stringValue, !filePath.isEmpty else {
                return (.failure(id: request.id, code: "invalid_params", message: "Missing 'path' parameter."), false)
            }
            let resolvedURL = URL(fileURLWithPath: filePath).resolvingSymlinksInPath().standardizedFileURL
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
            return (.success(id: request.id, result: .object(["paths": .array(paths.map(DaemonJSONValue.string))])), false)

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
            return (.success(id: request.id, result: .object(["text": .string(ws.promptText)])), false)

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
            return "macos"
        #elseif os(Linux)
            return "linux"
        #elseif os(Windows)
            return "windows"
        #else
            return "unknown"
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
        token: DaemonLaunchToken
    ) async throws -> DaemonHelloResponse {
        let response = try await send(
            DaemonRPCRequest(method: "daemon.hello", token: token.rawValue),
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
