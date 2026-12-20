#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif
import Foundation
import Logging
import RepoPromptACPProviders
import RepoPromptAgentProviderContracts
import RepoPromptAIContracts
import RepoPromptClaudeProvider
import RepoPromptCodexProvider
import RepoPromptDomainRuntime
import RepoPromptHTTPProviders
import RepoPromptPiRuntime
import RepoPromptPlatform
import RepoPromptProcess
import RepoPromptSecureStorage
import RepoPromptSettingsCore

// MARK: - App-Free HTTP / Oracle Host Adapters

private func daemonHTTPModelName(for model: AIModel) -> String {
    switch model {
    case let .openaiCustom(name),
         let .openaiCustomResponses(name),
         let .anthropicCustom(name),
         let .openrouterCustom(name),
         let .geminiCustom(name),
         let .deepseekCustom(name),
         let .fireworksCustom(name),
         let .azureCustom(name),
         let .grokCustom(name),
         let .groqCustom(name),
         let .zaiCustom(name),
         let .customProviderUser(name):
        name
    case let .customProvider(_, _, modelName):
        modelName
    default:
        "gpt-4o"
    }
}

private struct DaemonCustomOpenAIHTTPHost: CustomOpenAIHTTPHost, Sendable {
    func canStream(for _: AIModel) -> Bool {
        true
    }

    func modelName(for model: AIModel) -> String {
        daemonHTTPModelName(for: model)
    }

    func effectiveTemperature(for _: RepoPromptDomainRuntime.AIMessage, model _: AIModel) -> Double? {
        nil
    }

    func validateEndpoint(_ baseURL: String, apiKey _: String, customHeaders _: [String: String], consentEndpoint _: String?) throws {
        guard URL(string: baseURL) != nil else {
            throw CustomOpenAIProviderError.invalidResponse(message: "Invalid HTTP provider base URL: \(baseURL)")
        }
    }
}

private struct DaemonAnthropicHTTPHost: AnthropicHTTPHost, Sendable {
    func canStream(for _: AIModel) -> Bool {
        true
    }

    func modelName(for model: AIModel) -> String {
        daemonHTTPModelName(for: model)
    }

    func effectiveTemperature(for _: RepoPromptDomainRuntime.AIMessage, model _: AIModel) -> Double? {
        nil
    }
}

private struct DaemonOpenRouterHTTPHost: OpenRouterHTTPHost, Sendable {
    func canStream(for _: AIModel) -> Bool {
        true
    }

    func modelName(for model: AIModel) -> String {
        daemonHTTPModelName(for: model)
    }

    func effectiveTemperature(for _: RepoPromptDomainRuntime.AIMessage, model _: AIModel) -> Double? {
        nil
    }

    func configuration() -> OpenRouterConfiguration {
        OpenRouterConfiguration()
    }
}

// MARK: - App-Free Claude & Codex Host Adapters

#if !os(Windows)
    private struct DaemonClaudeConfigLease: ClaudeNativeConfigLease {
        let url: URL
        func release() {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private struct DaemonClaudeEnvironmentResolver: ClaudeCodeLaunchEnvironmentResolving {
        func resolve(
            variant _: ClaudeCodeRuntimeVariant,
            requestedModel: String?
        ) async throws -> ClaudeCompatiblePluginLaunchEnvironment {
            ClaudeCompatiblePluginLaunchEnvironment(
                effectiveModel: requestedModel,
                environmentOverrides: [:],
                removedEnvironmentKeys: [],
                backendID: nil
            )
        }
    }

    private final class DaemonClaudeSessionHost: ClaudeNativeSessionHosting, @unchecked Sendable {
        private let pidRegistry: DaemonExpectedAgentPIDRegistry
        private let mcpRunningCheck: @Sendable () async -> Bool
        private let stateDirectory: URL
        private let mcpExecutablePath: String

        init(
            pidRegistry: DaemonExpectedAgentPIDRegistry,
            mcpRunningCheck: @escaping @Sendable () async -> Bool,
            stateDirectory: URL,
            mcpExecutablePath: String
        ) {
            self.pidRegistry = pidRegistry
            self.mcpRunningCheck = mcpRunningCheck
            self.stateDirectory = stateDirectory
            self.mcpExecutablePath = mcpExecutablePath
        }

        func repoPromptPermissionMatch(toolName _: String, requestPayload _: [String: Any]) -> ClaudeNativePermissionMatch? {
            nil
        }

        func filterEnvironment(_ environment: [String: String], variant _: ClaudeCodeRuntimeVariant) async -> [String: String] {
            environment
        }

        func mergeCurrentCarrier(into environment: [String: String]) -> [String: String] {
            DomainChildLaunchEnvironmentBridge.mergingCarrier(DomainChildLaunchContext.current, into: environment)
        }

        func processEnvironmentOverrides(for _: AgentCLIToolContext) -> [String: String] {
            [:]
        }

        func hasModelSpecifier(_ model: String?) -> Bool {
            guard let trimmed = model?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
            return !trimmed.isEmpty && trimmed != AgentModelDefaults.defaultModelRawValue
        }

        func explicitEffortLevel(for _: String?) -> ClaudeCodeEffortLevel? {
            nil
        }

        func isDefaultModel(_ model: String) -> Bool {
            model.isEmpty || model == AgentModelDefaults.defaultModelRawValue
        }

        func shouldSuppressAbortArtifact(_: String) -> Bool {
            false
        }

        func validateReadSourceFD(_: Int32, label _: String) throws {}

        func supplementedPathHints(_ hints: [String]) -> [String] {
            hints + AntigravityCLILocator.defaultAdditionalSearchPaths()
        }

        func expectedAgentClientName(for _: ClaudeCodeRuntimeVariant) -> String? {
            AgentProviderKind.claudeMCPClientID
        }

        func isRawEventFileLoggingEnabled() -> Bool {
            false
        }

        func makeRawEventLogFileURL(workspacePath _: String?, sessionID _: String) -> URL? {
            nil
        }

        func recordLastRawEventLogFileURL(_: URL) {}

        func isReasoningExtractionEnabled() -> Bool {
            true
        }

        func appendReasoningDebug(_: String) {}

        func isRepoPromptToolName(_ name: String) -> Bool {
            name.hasPrefix("mcp__RepoPrompt__")
        }

        #if DEBUG
            func debugStatusLineArguments(launchArguments _: [String], isFirstParty _: Bool, providerArguments _: [String]) -> [String] {
                []
            }
        #endif

        func isMCPServerRunning() async -> Bool {
            await mcpRunningCheck()
        }

        func prepareMCPLaunchConfig() async throws -> any ClaudeNativeConfigLease {
            let configDir = stateDirectory.appendingPathComponent("ClaudeMCP", isDirectory: true)
            try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
            let url = configDir.appendingPathComponent("mcp-\(UUID().uuidString).json")
            let env = DomainChildLaunchEnvironmentBridge.environmentEntries(for: DomainChildLaunchContext.current)
            let envDict = Dictionary(uniqueKeysWithValues: env.map { ($0.name, $0.value) })
            let payload: [String: Any] = [
                "mcpServers": [
                    RepoPromptMCPServerConfiguration.defaultServerName: [
                        "command": mcpExecutablePath,
                        "args": [String](),
                        "env": envDict
                    ]
                ]
            ]
            let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
            try data.write(to: url, options: .atomic)
            return DaemonClaudeConfigLease(url: url)
        }

        func registerExpectedAgentPID(_ pid: pid_t, clientName: String, runID: UUID) async {
            await pidRegistry.register(pid: PlatformProcessID(rawValue: Int64(pid)), clientName: clientName, runID: runID)
        }

        func clearExpectedAgentPID(_ pid: pid_t, clientName: String, runID: UUID) async {
            await pidRegistry.clear(pid: PlatformProcessID(rawValue: Int64(pid)), clientName: clientName, runID: runID)
        }
    }

    private struct DaemonCodexLaunchHost: CodexAppServerLaunchHost, Sendable {
        let applicationVersion: String
        let stateDirectory: URL

        func buildEnvironment(enableDebugLogging _: Bool) async -> [String: String] {
            ProcessInfo.processInfo.environment
        }

        func resolveRuntime(
            commandName: String,
            environment: [String: String],
            additionalPathHints: [String],
            enableDebugLogging _: Bool
        ) -> CodexProviderExecutableResolution {
            let resolved = CommandPathResolver.resolve(
                commandName,
                environment: environment,
                additionalPaths: additionalPathHints + AntigravityCLILocator.defaultAdditionalSearchPaths(environment: environment),
                preferredBasenames: [commandName],
                shellLookupMode: .disabled
            )
            guard CommandPathResolver.launchability(of: resolved) == .launchable else {
                let message = "Codex executable '\(commandName)' not found in PATH."
                return CodexProviderExecutableResolution(
                    commandName: commandName,
                    resolvedCommand: resolved,
                    status: .externalOverrideInvalid,
                    runtime: nil,
                    userMessage: message,
                    debugMessage: message
                )
            }
            let codexHome = stateDirectory.appendingPathComponent("CodexHome", isDirectory: true)
            let sqliteHome = codexHome.appendingPathComponent("sqlite", isDirectory: true)
            let runtime = CodexProviderRuntime.Runtime(
                executableURL: URL(fileURLWithPath: resolved),
                version: CodexProviderRuntime.Version(major: 0, minor: 170, patch: 0),
                source: .externalOverride,
                statePaths: CodexProviderRuntime.StatePaths(codexHome: codexHome, sqliteHome: sqliteHome)
            )
            return CodexProviderExecutableResolution(
                commandName: commandName,
                resolvedCommand: resolved,
                status: .available,
                runtime: runtime,
                userMessage: "Codex ready at \(resolved)",
                debugMessage: "Codex resolved to \(resolved)"
            )
        }

        func prepareState(for _: CodexProviderRuntime.Runtime) throws {}

        func processEnvironmentForCurrentLaunch(_ baseEnvironment: [String: String]) -> [String: String] {
            DomainChildLaunchEnvironmentBridge.mergingCarrier(DomainChildLaunchContext.current, into: baseEnvironment)
        }

        func filterEnvironment(_ environment: [String: String], explicitOverrides: [String: String]) async -> [String: String] {
            var merged = environment
            for (k, v) in explicitOverrides {
                merged[k] = v
            }
            return merged
        }

        func baseProcessArguments(
            runtime _: CodexProviderRuntime.Runtime,
            provisionsRepoPromptMCP _: Bool,
            featurePolicy _: CodexProcessConfiguration.FeaturePolicy,
            reasoningSummary _: CodexProcessConfiguration.ReasoningSummary?
        ) throws -> [String] {
            ["app-server"]
        }

        func computerUseProcessArguments(runtime _: CodexProviderRuntime.Runtime) throws -> [String] {
            []
        }
    }
#endif

// MARK: - DaemonAgentExecutionCoordinator

/// Manages live provider session runtimes (`PiNativeSessionController`, `ACPAgentSessionController`
/// for Antigravity/OpenCode/Devin/Grok Build/Cursor, `ClaudeNativeProcessSessionController`,
/// `CodexAppServerClient`, and `RepoPromptHTTPProviders`), streaming events to `DaemonEventHub`,
/// interactive approvals through `DaemonInteractionCoordinator`, and durable persistence via
/// `DaemonEngineContainer` (`SessionCatalogStore` + JSON transcript sidecars).
package actor DaemonAgentExecutionCoordinator {
    package struct Configuration: Sendable {
        package let buildVersion: String
        package let allowsProviderProcessLaunchForTesting: Bool
        package let providerExecutableOverrides: [String: String]
        package let interactionTimeoutSeconds: Double
        package let suppressPiDeterminismFlags: Bool

        package init(
            buildVersion: String = "0.0.0-dev",
            allowsProviderProcessLaunchForTesting: Bool = false,
            providerExecutableOverrides: [String: String] = [:],
            interactionTimeoutSeconds: Double = 60,
            suppressPiDeterminismFlags: Bool = false
        ) {
            self.buildVersion = buildVersion
            self.allowsProviderProcessLaunchForTesting = allowsProviderProcessLaunchForTesting
            self.providerExecutableOverrides = providerExecutableOverrides
            self.interactionTimeoutSeconds = interactionTimeoutSeconds
            self.suppressPiDeterminismFlags = suppressPiDeterminismFlags
        }
    }

    private struct SessionRecord {
        let uuid: UUID
        var detail: DaemonAgentSessionDetail
        var providerSessionID: String?
        var model: String?
        var thinkingLevel: String?
        /// Claude runtime variant (standard/glm/kimi/customCompatible), bound at
        /// session creation. In-memory only, matching model/thinkingLevel: a
        /// daemon restart reloads the session as `.standard`.
        var claudeVariant: ClaudeCodeRuntimeVariant?
    }

    private final class LivePiSession {
        let controller: PiNativeSessionController
        let eventTask: Task<Void, Never>
        var turnWaiters: [UUID: CheckedContinuation<String, Error>] = [:]
        var streamedBuffer = ""

        init(controller: PiNativeSessionController, eventTask: Task<Void, Never>) {
            self.controller = controller
            self.eventTask = eventTask
        }
    }

    private final class LiveACPSession {
        let providerID: ACPProviderID
        let controller: ACPAgentSessionController
        let host: DaemonACPSessionHost
        let eventTask: Task<Void, Never>
        var streamedBuffer = ""
        var activeTurnCount = 0

        init(
            providerID: ACPProviderID,
            controller: ACPAgentSessionController,
            host: DaemonACPSessionHost,
            eventTask: Task<Void, Never>
        ) {
            self.providerID = providerID
            self.controller = controller
            self.host = host
            self.eventTask = eventTask
        }
    }

    #if !os(Windows)
        private final class LiveClaudeSession {
            let controller: ClaudeNativeProcessSessionController
            let eventTask: Task<Void, Never>
            var turnWaiters: [UUID: CheckedContinuation<String, Error>] = [:]
            var streamedBuffer = ""

            init(controller: ClaudeNativeProcessSessionController, eventTask: Task<Void, Never>) {
                self.controller = controller
                self.eventTask = eventTask
            }
        }
    #endif

    private let engine: DaemonEngineContainer
    private let eventHub: DaemonEventHub
    private let interactionCoordinator: DaemonInteractionCoordinator
    private let configuration: Configuration
    private let onActiveRunStart: @Sendable (String) async -> Void
    private let onActiveRunFinish: @Sendable (String) async -> Void
    private let logger: Logger

    private var sessions: [String: SessionRecord] = [:]
    private var livePiSessions: [String: LivePiSession] = [:]
    private var liveACPSessions: [String: LiveACPSession] = [:]
    #if !os(Windows)
        private var liveClaudeSessions: [String: LiveClaudeSession] = [:]
        private var liveCodexClients: [String: CodexAppServerClient] = [:]
    #endif
    private var activeTurnTasks: [String: Task<Void, Never>] = [:]

    package init(
        engine: DaemonEngineContainer,
        eventHub: DaemonEventHub,
        interactionCoordinator: DaemonInteractionCoordinator,
        configuration: Configuration = Configuration(),
        onActiveRunStart: @escaping @Sendable (String) async -> Void = { _ in },
        onActiveRunFinish: @escaping @Sendable (String) async -> Void = { _ in },
        logger: Logger = Logger(label: "com.repoprompt.ce.daemon.agents")
    ) {
        self.engine = engine
        self.eventHub = eventHub
        self.interactionCoordinator = interactionCoordinator
        self.configuration = configuration
        self.onActiveRunStart = onActiveRunStart
        self.onActiveRunFinish = onActiveRunFinish
        self.logger = logger
    }

    package func loadPersistedSessions() async {
        let loaded = await engine.loadPersistedSessionSidecars()
        for (uuid, detail) in loaded where sessions[detail.summary.id] == nil {
            sessions[detail.summary.id] = SessionRecord(
                uuid: uuid,
                detail: detail,
                providerSessionID: nil,
                model: nil,
                thinkingLevel: nil,
                claudeVariant: nil
            )
        }
    }

    // MARK: - Session Queries & Lifecycle

    package func hasSession(id: String) -> Bool {
        sessions[id] != nil
    }

    package func listSessions() -> [DaemonAgentSessionSummary] {
        sessions.values
            .map(\.detail.summary)
            .sorted { $0.id < $1.id }
    }

    package func getSession(id: String) -> DaemonAgentSessionDetail? {
        sessions[id]?.detail
    }

    package func createSession(
        providerId: String,
        title: String?,
        workspaceId: String?,
        model: String? = nil,
        thinkingLevel: String? = nil,
        claudeVariant: ClaudeCodeRuntimeVariant? = nil
    ) async -> DaemonAgentSessionDetail {
        let resolvedWorkspaceId: String? = if let workspaceId, !workspaceId.isEmpty {
            workspaceId
        } else {
            await engine.activeWorkspaceIdentifier()
        }
        let sessionUUID = UUID()
        let id = "sess-\(sessionUUID.uuidString.prefix(8).lowercased())"
        let resolvedTitle = (title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? title!
            : "Session (\(providerId))"
        let summary = DaemonAgentSessionSummary(
            id: id,
            title: resolvedTitle,
            providerId: providerId,
            workspaceId: resolvedWorkspaceId,
            status: "idle",
            messageCount: 0
        )
        let detail = DaemonAgentSessionDetail(summary: summary, messages: [])
        sessions[id] = SessionRecord(
            uuid: sessionUUID,
            detail: detail,
            providerSessionID: nil,
            model: model,
            thinkingLevel: thinkingLevel,
            claudeVariant: providerId.lowercased() == "claude" ? claudeVariant : nil
        )
        await engine.persistSessionSidecarAndCatalog(detail: detail, sessionUUID: sessionUUID)
        if let encoded = try? DaemonJSONValue.fromEncodable(detail) {
            _ = await eventHub.publish(
                topic: "agent.state",
                sessionId: id,
                workspaceId: resolvedWorkspaceId,
                payload: encoded
            )
        }
        return detail
    }

    package func listCommands(sessionId: String?) async -> DaemonJSONValue {
        var commands: [DaemonJSONValue] = [
            .object(["name": .string("compact"), "description": .string("Compact conversation context"), "source": .string("builtin")]),
            .object(["name": .string("goal"), "description": .string("Set session goal"), "source": .string("builtin")]),
            .object(["name": .string("clear"), "description": .string("Clear current composer"), "source": .string("builtin")]),
            .object(["name": .string("handoff"), "description": .string("Create session handoff"), "source": .string("builtin")])
        ]

        var seen: Set = ["compact", "goal", "clear", "handoff"]

        if let sessionId, let livePi = livePiSessions[sessionId] {
            let discovered = await livePi.controller.discoveredSlashCommands()
            for cmd in discovered where seen.insert(cmd.name).inserted {
                commands.append(.object([
                    "name": .string(cmd.name),
                    "description": cmd.description.map(DaemonJSONValue.string) ?? .null,
                    "source": .string(cmd.source ?? "pi")
                ]))
            }
        }

        let persistedPiCommands = PiCommandRegistry.resolvedCommands()
        for cmd in persistedPiCommands where seen.insert(cmd.name).inserted {
            commands.append(.object([
                "name": .string(cmd.name),
                "description": cmd.description.map(DaemonJSONValue.string) ?? .null,
                "source": .string(cmd.source ?? "pi")
            ]))
        }

        return .object(["commands": .array(commands)])
    }

    package func hasLiveACPProcess(sessionId: String) async -> Bool {
        guard let live = liveACPSessions[sessionId] else { return false }
        return await live.controller.hasLiveProviderSession
    }

    /// Invoked whenever `permissions.set_provider` or `agent.set_permission_level` mutates
    /// provider permissions so Antigravity's `antigravityFullAccessAuthority` fence takes effect
    /// immediately on live sessions (forcing child process shutdown when `.yolo` is revoked!).
    package func handlePermissionLevelChanged(providerId: String, level: String) async {
        let normalized = providerId.lowercased()
        if normalized == "antigravity" {
            let parsed = AntigravityPermissionLevel(rawValue: level) ?? .autoEdit
            let isYolo = parsed == .yolo
            var retiredSessionIDs: [String] = []
            for (sessionId, live) in liveACPSessions where live.providerID == .antigravity {
                do {
                    try await live.controller.applyAntigravityPermissionMode(
                        parsed.rawValue,
                        yolo: isYolo,
                        allowPrivilegeIncrease: true
                    )
                } catch {
                    logger.warning(
                        "Antigravity permission mode transition failed; shutting down controller",
                        metadata: ["sessionId": "\(sessionId)", "error": "\(error)"]
                    )
                    await live.controller.shutdown()
                }
                let stillLive = await live.controller.hasLiveProviderSession
                if !stillLive {
                    live.eventTask.cancel()
                    retiredSessionIDs.append(sessionId)
                }
            }
            for id in retiredSessionIDs {
                liveACPSessions.removeValue(forKey: id)
            }
        } else if normalized == "pi" {
            // Pi tool profile & approval gate are bound at process launch; retire idle/stale Pi
            // processes when permission level changes so the next turn launches with the new gate.
            let existing = livePiSessions
            livePiSessions.removeAll()
            for (_, live) in existing {
                await live.controller.shutdown()
                live.eventTask.cancel()
            }
        }
    }

    package func compactSession(
        sessionId: String,
        customInstructions: String? = nil
    ) async throws -> DaemonAgentSessionDetail {
        guard let existing = sessions[sessionId] else {
            throw DaemonEngineError.invalidParams("Unknown agent session: \(sessionId)")
        }
        if existing.detail.summary.providerId.lowercased() == "pi",
           let livePi = livePiSessions[sessionId]
        {
            _ = try await livePi.controller.compactSession(customInstructions: customInstructions)
        }
        return sessions[sessionId]?.detail ?? existing.detail
    }

    package func stopSession(sessionId: String) async throws -> DaemonAgentSessionDetail {
        guard var record = sessions[sessionId] else {
            throw DaemonEngineError.invalidParams("Unknown agent session: \(sessionId)")
        }

        await interactionCoordinator.cancelInteractions(
            forSessionID: sessionId,
            reason: "session_stopped",
            eventHub: eventHub
        )

        activeTurnTasks.removeValue(forKey: sessionId)?.cancel()

        if let livePi = livePiSessions.removeValue(forKey: sessionId) {
            _ = await livePi.controller.interruptTurn(reason: "session_stopped")
            await livePi.controller.shutdown()
            livePi.eventTask.cancel()
            for (_, waiter) in livePi.turnWaiters {
                waiter.resume(throwing: CancellationError())
            }
            livePi.turnWaiters.removeAll()
        }

        if let liveACP = liveACPSessions.removeValue(forKey: sessionId) {
            await liveACP.controller.cancelPrompt()
            await liveACP.controller.shutdown()
            liveACP.eventTask.cancel()
        }

        #if !os(Windows)
            if let liveClaude = liveClaudeSessions.removeValue(forKey: sessionId) {
                _ = await liveClaude.controller.interruptTurn(reason: "session_stopped")
                await liveClaude.controller.shutdown()
                liveClaude.eventTask.cancel()
                for (_, waiter) in liveClaude.turnWaiters {
                    waiter.resume(throwing: CancellationError())
                }
                liveClaude.turnWaiters.removeAll()
            }
            if let codex = liveCodexClients.removeValue(forKey: sessionId) {
                await codex.stop()
            }
        #endif

        await onActiveRunFinish(sessionId)

        let updatedSummary = DaemonAgentSessionSummary(
            id: record.detail.summary.id,
            title: record.detail.summary.title,
            providerId: record.detail.summary.providerId,
            workspaceId: record.detail.summary.workspaceId,
            status: "stopped",
            messageCount: record.detail.messages.count
        )
        let updatedDetail = DaemonAgentSessionDetail(summary: updatedSummary, messages: record.detail.messages)
        record.detail = updatedDetail
        sessions[sessionId] = record
        await engine.persistSessionSidecarAndCatalog(detail: updatedDetail, sessionUUID: record.uuid)

        if let encoded = try? DaemonJSONValue.fromEncodable(updatedDetail) {
            _ = await eventHub.publish(
                topic: "agent.state",
                sessionId: sessionId,
                workspaceId: updatedDetail.summary.workspaceId,
                payload: encoded
            )
        }
        return updatedDetail
    }

    package func shutdownAll() async {
        let allIDs = Array(sessions.keys)
        for id in allIDs {
            if livePiSessions[id] != nil || liveACPSessions[id] != nil {
                _ = try? await stopSession(sessionId: id)
            }
        }
        for (_, live) in livePiSessions {
            await live.controller.shutdown()
            live.eventTask.cancel()
        }
        livePiSessions.removeAll()
        for (_, live) in liveACPSessions {
            await live.controller.shutdown()
            live.eventTask.cancel()
        }
        liveACPSessions.removeAll()
        #if !os(Windows)
            for (_, live) in liveClaudeSessions {
                await live.controller.shutdown()
                live.eventTask.cancel()
            }
            liveClaudeSessions.removeAll()
            for (_, codex) in liveCodexClients {
                await codex.stop()
            }
            liveCodexClients.removeAll()
        #endif
    }

    // MARK: - Live Message Dispatch

    package func sendMessage(
        sessionId: String,
        text: String,
        model: String? = nil,
        thinkingLevel: String? = nil,
        attachmentPaths: [String] = [],
        steer: Bool = false
    ) async throws -> DaemonAgentSessionDetail {
        guard var record = sessions[sessionId] else {
            throw DaemonEngineError.invalidParams("Unknown agent session: \(sessionId)")
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DaemonEngineError.invalidParams("Message 'text' must be non-empty.")
        }

        if let model, !model.isEmpty { record.model = model }
        if let thinkingLevel, !thinkingLevel.isEmpty { record.thinkingLevel = thinkingLevel }

        let now = DaemonTimestamp.nowISO8601()
        var messages = record.detail.messages
        messages.append(
            DaemonAgentTranscriptEntry(
                id: UUID().uuidString,
                role: "user",
                text: text,
                timestampISO8601: now
            )
        )
        let runningSummary = DaemonAgentSessionSummary(
            id: record.detail.summary.id,
            title: record.detail.summary.title,
            providerId: record.detail.summary.providerId,
            workspaceId: record.detail.summary.workspaceId,
            status: "running",
            messageCount: messages.count
        )
        record.detail = DaemonAgentSessionDetail(summary: runningSummary, messages: messages)
        sessions[sessionId] = record
        if let encodedRunning = try? DaemonJSONValue.fromEncodable(record.detail) {
            _ = await eventHub.publish(
                topic: "agent.state",
                sessionId: sessionId,
                workspaceId: record.detail.summary.workspaceId,
                payload: encodedRunning
            )
        }

        let runKey = "\(sessionId)-\(UUID().uuidString.prefix(8))"
        await onActiveRunStart(runKey)
        defer {
            Task { await self.onActiveRunFinish(runKey) }
        }

        let providerId = record.detail.summary.providerId.lowercased()
        let workspaceRoot = await engine.activeWorkspacePrimaryRoot(workspaceID: record.detail.summary.workspaceId)

        let assistantText: String
        let finalStatus: String

        do {
            switch providerId {
            case "pi":
                assistantText = try await executePiTurn(
                    sessionId: sessionId,
                    text: text,
                    model: record.model,
                    thinkingLevel: record.thinkingLevel,
                    attachmentPaths: attachmentPaths,
                    workspaceRoot: workspaceRoot
                )
                finalStatus = "completed"

            case "antigravity", "opencode", "devin", "grok-build", "cursor", "muse":
                assistantText = try await executeACPTurn(
                    sessionId: sessionId,
                    providerId: providerId,
                    text: text,
                    model: record.model,
                    attachmentPaths: attachmentPaths,
                    workspaceRoot: workspaceRoot,
                    steer: steer
                )
                finalStatus = "completed"

            case "claude":
                assistantText = try await executeClaudeTurn(
                    sessionId: sessionId,
                    text: text,
                    model: record.model,
                    workspaceRoot: workspaceRoot
                )
                finalStatus = "completed"

            case "codex":
                assistantText = try await executeCodexTurn(
                    sessionId: sessionId,
                    text: text,
                    model: record.model,
                    workspaceRoot: workspaceRoot
                )
                finalStatus = "completed"

            default:
                if DaemonEngineContainer.credentialSpecByID[providerId] != nil {
                    assistantText = try await executeHTTPTurn(
                        sessionId: sessionId,
                        providerId: providerId,
                        text: text,
                        model: record.model,
                        eventTopic: "agent.delta"
                    )
                    finalStatus = "completed"
                } else {
                    assistantText = "[\(providerId)] Unsupported provider '\(providerId)'."
                    finalStatus = "failed"
                }
            }
        } catch is CancellationError {
            assistantText = "[\(providerId)] Turn stopped."
            finalStatus = "stopped"
        } catch {
            assistantText = "[\(providerId)] \(error.localizedDescription)"
            finalStatus = "failed"
            _ = await eventHub.publish(
                topic: "agent.delta",
                sessionId: sessionId,
                workspaceId: record.detail.summary.workspaceId,
                payload: .object([
                    "role": .string("assistant"),
                    "text": .string(assistantText),
                    "error": .bool(true)
                ])
            )
        }

        var updatedRecord = sessions[sessionId] ?? record
        var updatedMessages = updatedRecord.detail.messages
        updatedMessages.append(
            DaemonAgentTranscriptEntry(
                id: UUID().uuidString,
                role: "assistant",
                text: assistantText,
                timestampISO8601: DaemonTimestamp.nowISO8601()
            )
        )
        let finalSummary = DaemonAgentSessionSummary(
            id: updatedRecord.detail.summary.id,
            title: updatedRecord.detail.summary.title,
            providerId: updatedRecord.detail.summary.providerId,
            workspaceId: updatedRecord.detail.summary.workspaceId,
            status: finalStatus,
            messageCount: updatedMessages.count
        )
        let finalDetail = DaemonAgentSessionDetail(summary: finalSummary, messages: updatedMessages)
        updatedRecord.detail = finalDetail
        sessions[sessionId] = updatedRecord
        await engine.persistSessionSidecarAndCatalog(detail: finalDetail, sessionUUID: updatedRecord.uuid)

        if let encoded = try? DaemonJSONValue.fromEncodable(finalDetail) {
            _ = await eventHub.publish(
                topic: "agent.state",
                sessionId: sessionId,
                workspaceId: finalDetail.summary.workspaceId,
                payload: encoded
            )
        }
        return finalDetail
    }

    // MARK: - Oracle HTTP Send (`oracle.send`)

    package func sendOracleMessage(
        providerId: String,
        model: String?,
        prompt: String,
        systemPrompt: String = "You are a helpful engineering assistant.",
        laneId: String? = nil
    ) async throws -> DaemonJSONValue {
        let resolvedLane = laneId ?? "oracle-\(UUID().uuidString.prefix(8).lowercased())"
        let runKey = "oracle-\(resolvedLane)"
        await onActiveRunStart(runKey)
        defer {
            Task { await self.onActiveRunFinish(runKey) }
        }
        let reply = try await executeHTTPTurn(
            sessionId: resolvedLane,
            providerId: providerId.lowercased(),
            text: prompt,
            systemPrompt: systemPrompt,
            model: model,
            eventTopic: "oracle.delta"
        )
        return .object([
            "laneId": .string(resolvedLane),
            "providerId": .string(providerId),
            "text": .string(reply)
        ])
    }

    // MARK: - Provider Refresh (`providers.refresh`)

    package func refreshProviders(
        catalog: DaemonProviderCatalog,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) async -> [DaemonProviderDescriptor] {
        // Probe Pi models/commands when allowed and binary is installed.
        if (try? ProviderProcessLaunchPolicy.check(allowsLaunchInTests: configuration.allowsProviderProcessLaunchForTesting)) != nil {
            let piBinary = configuration.providerExecutableOverrides["pi"]
                ?? catalog.currentSnapshot(environment: environment).first(where: { $0.id == "pi" })?.executablePath
            if let piBinary, CommandPathResolver.launchability(of: piBinary) == .launchable, let result = try? await PiConnectionProbe.probe(timeout: 20) {
                if !result.models.isEmpty {
                    _ = PiModelRegistry.update(records: PiModelRegistry.records(from: result.models))
                }
                if !result.commands.isEmpty {
                    _ = PiCommandRegistry.update(commands: result.commands)
                }
            }
        }

        let refreshed = catalog.currentSnapshot(environment: environment)
        if let encoded = try? DaemonJSONValue.fromEncodable(refreshed) {
            _ = await eventHub.publish(topic: "providers.updated", payload: .object(["providers": encoded]))
        }
        return refreshed
    }

    // MARK: - 1. Pi Agent (`PiNativeSessionController`)

    private func executePiTurn(
        sessionId: String,
        text: String,
        model: String?,
        thinkingLevel: String?,
        attachmentPaths: [String],
        workspaceRoot: String?
    ) async throws -> String {
        try ProviderProcessLaunchPolicy.check(allowsLaunchInTests: configuration.allowsProviderProcessLaunchForTesting)

        let live = try await ensureLivePiSession(
            sessionId: sessionId,
            model: model,
            workspaceRoot: workspaceRoot
        )
        live.streamedBuffer = ""

        if let thinkingLevel, !thinkingLevel.isEmpty {
            try? await live.controller.applyThinkingLevel(thinkingLevel)
        }

        let encodedImages: [NativeAgentRuntimeImage]
        if !attachmentPaths.isEmpty {
            let attachments = attachmentPaths.map { path in
                AgentFileAttachment(
                    id: UUID(),
                    source: .localFile(path: path),
                    kind: .image,
                    fileName: URL(fileURLWithPath: path).lastPathComponent
                )
            }
            encodedImages = try PiPromptImageEncoder.encode(attachments)
        } else {
            encodedImages = []
        }

        let turnID = try await live.controller.sendUserMessage(text, images: encodedImages)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                live.turnWaiters[turnID] = continuation
            }
        } onCancel: {
            Task {
                await self.cancelPiWaiter(sessionId: sessionId, turnID: turnID)
            }
        }
    }

    private func cancelPiWaiter(sessionId: String, turnID: UUID) {
        if let live = livePiSessions[sessionId],
           let waiter = live.turnWaiters.removeValue(forKey: turnID)
        {
            waiter.resume(throwing: CancellationError())
        }
    }

    private func ensureLivePiSession(
        sessionId: String,
        model: String?,
        workspaceRoot: String?
    ) async throws -> LivePiSession {
        if let existing = livePiSessions[sessionId] {
            let hasActive = await existing.controller.hasActiveSession
            if hasActive {
                return existing
            }
            await existing.controller.shutdown()
            existing.eventTask.cancel()
            livePiSessions.removeValue(forKey: sessionId)
        }

        let permissionLevel = PiAgentToolPreferences.permissionLevel(
            store: engine.preferenceStore,
            secureStore: engine.permissionStore
        )
        let toolProfile: PiProviderRuntimeBridge.ToolProfile = switch permissionLevel {
        case .mcpOnly: .mcpOnly
        case .readOnly: .readOnly
        case .fullAccess: .standard
        }

        let overridePath = configuration.providerExecutableOverrides["pi"]
        let executableURL = overridePath.map { URL(fileURLWithPath: $0) }
        let workingDir = workspaceRoot.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? engine.layout.stateDirectory

        let mcpHost = DaemonPiMCPHostController(
            pidRegistry: engine.pidRegistry,
            serverRunningCheck: { [engine] in await engine.isMCPRunning() }
        )

        let runID = sessions[sessionId]?.uuid ?? UUID()
        let controller = PiNativeSessionController(
            options: .init(
                executableURL: executableURL,
                workingDirectory: workingDir,
                expectedPIDMCPClientName: PiProviderRuntimeBridge.mcpClientName,
                mcpHost: mcpHost,
                toolProfile: toolProfile,
                loadsApprovalGate: permissionLevel.loadsInteractiveApprovalGate,
                suppressDeterminismFlags: configuration.suppressPiDeterminismFlags || overridePath != nil
            ),
            runID: runID
        )

        await controller.ensureEventsStreamReady()
        let stream = await controller.events
        let workspaceId = sessions[sessionId]?.detail.summary.workspaceId

        let eventTask = Task { [weak self] in
            for await event in stream {
                guard let self else { break }
                await handlePiEvent(event, sessionId: sessionId, workspaceId: workspaceId, controller: controller)
            }
        }

        let live = LivePiSession(controller: controller, eventTask: eventTask)
        livePiSessions[sessionId] = live

        do {
            let ref = try await controller.startOrResume(
                existingSessionID: sessions[sessionId]?.providerSessionID,
                model: model,
                effortLevel: nil as NativeAgentRuntimeEffortLevel?,
                systemPromptOverride: nil as String?
            )
            if let sid = ref.sessionID {
                sessions[sessionId]?.providerSessionID = sid
            }
            let commands = await controller.discoveredSlashCommands()
            if !commands.isEmpty {
                _ = PiCommandRegistry.update(commands: commands)
            }
            return live
        } catch {
            livePiSessions.removeValue(forKey: sessionId)
            eventTask.cancel()
            await controller.shutdown()
            throw error
        }
    }

    private func handlePiEvent(
        _ event: NativeAgentRuntimeEvent,
        sessionId: String,
        workspaceId: String?,
        controller: PiNativeSessionController
    ) async {
        switch event {
        case let .stream(result):
            if let text = result.text, !text.isEmpty,
               result.type == "content" || result.type == "final_content"
            {
                if result.type == "final_content", livePiSessions[sessionId]?.streamedBuffer.isEmpty == true {
                    livePiSessions[sessionId]?.streamedBuffer = text
                } else if result.type == "content" {
                    livePiSessions[sessionId]?.streamedBuffer += text
                }
                _ = await eventHub.publish(
                    topic: "agent.delta",
                    sessionId: sessionId,
                    workspaceId: workspaceId,
                    payload: .object([
                        "role": .string("assistant"),
                        "text": .string(text)
                    ])
                )
            }
            if let reasoning = result.reasoning, !reasoning.isEmpty {
                _ = await eventHub.publish(
                    topic: "agent.delta",
                    sessionId: sessionId,
                    workspaceId: workspaceId,
                    payload: .object([
                        "role": .string("assistant"),
                        "reasoning": .string(reasoning)
                    ])
                )
            }
            if result.type == "tool_call" || result.type == "tool_result" {
                var payload: [String: DaemonJSONValue] = [
                    "phase": .string(result.type == "tool_call" ? "call" : "result"),
                    "toolName": .string(result.toolName ?? "tool")
                ]
                if let args = result.toolArgs { payload["toolArgs"] = .string(args) }
                if let output = result.toolOutput { payload["toolOutput"] = .string(output) }
                if let isError = result.toolIsError { payload["isError"] = .bool(isError) }
                _ = await eventHub.publish(
                    topic: "agent.tool",
                    sessionId: sessionId,
                    workspaceId: workspaceId,
                    payload: .object(payload)
                )
            }
            if result.promptTokens != nil || result.completionTokens != nil || result.cost != nil {
                var usage: [String: DaemonJSONValue] = [:]
                if let prompt = result.promptTokens { usage["promptTokens"] = .int(prompt) }
                if let completion = result.completionTokens { usage["completionTokens"] = .int(completion) }
                if let cost = result.cost { usage["cost"] = .double(cost) }
                _ = await eventHub.publish(
                    topic: "agent.usage",
                    sessionId: sessionId,
                    workspaceId: workspaceId,
                    payload: .object(usage)
                )
            }

        case let .approvalRequest(request):
            let requestID = request.requestID.displayValue
            let payload: [String: DaemonJSONValue] = [
                "requestId": .string(requestID),
                "method": .string(request.method),
                "title": .string(request.title),
                "reason": request.reason.map(DaemonJSONValue.string) ?? .null,
                "command": request.command.map(DaemonJSONValue.string) ?? .null
            ]
            let timeout = configuration.interactionTimeoutSeconds
            let coordinator = interactionCoordinator
            let hub = eventHub
            Task {
                let resolution = await coordinator.requestInteraction(
                    interactionId: requestID,
                    kind: "pi_extension_ui",
                    sessionId: sessionId,
                    timeoutSeconds: timeout,
                    payload: .object(payload),
                    eventHub: hub
                )
                let decision = Self.mapInteractionResolutionToApprovalDecision(
                    resolution,
                    enforceStrictOneTime: true
                )
                await controller.respondToPermissionRequest(id: requestID, decision: decision)
            }

        case let .turnCompleted(turnID, status):
            guard let live = livePiSessions[sessionId] else { return }
            let output = live.streamedBuffer
            if let waiter = live.turnWaiters.removeValue(forKey: turnID) {
                switch status {
                case .completed:
                    waiter.resume(returning: output)
                case .cancelled:
                    waiter.resume(throwing: CancellationError())
                case .failed, .claudeSizeFailure:
                    waiter.resume(throwing: DaemonEngineError.readFailed("Pi turn failed"))
                }
            }

        case let .turnsCompleted(turnIDs, status):
            guard let live = livePiSessions[sessionId] else { return }
            let output = live.streamedBuffer
            for turnID in turnIDs {
                if let waiter = live.turnWaiters.removeValue(forKey: turnID) {
                    switch status {
                    case .completed:
                        waiter.resume(returning: output)
                    case .cancelled:
                        waiter.resume(throwing: CancellationError())
                    case .failed, .claudeSizeFailure:
                        waiter.resume(throwing: DaemonEngineError.readFailed("Pi turn failed"))
                    }
                }
            }

        case let .error(message):
            guard let live = livePiSessions[sessionId] else { return }
            let waiters = live.turnWaiters
            live.turnWaiters.removeAll()
            for (_, waiter) in waiters {
                waiter.resume(throwing: DaemonEngineError.readFailed(message))
            }

        case .rateLimit, .runtimeInit, .approvalCancelled, .providerTurnStarted:
            break
        }
    }

    // MARK: - 2. Google Antigravity & ACP Providers (`ACPAgentSessionController`)

    private func executeACPTurn(
        sessionId: String,
        providerId: String,
        text: String,
        model: String?,
        attachmentPaths: [String],
        workspaceRoot: String?,
        steer: Bool
    ) async throws -> String {
        try ProviderProcessLaunchPolicy.check(allowsLaunchInTests: configuration.allowsProviderProcessLaunchForTesting)

        let attachments = attachmentPaths.map { path in
            AgentFileAttachment(
                id: UUID(),
                source: .localFile(path: path),
                kind: .image,
                fileName: URL(fileURLWithPath: path).lastPathComponent
            )
        }

        let live = try await ensureLiveACPSession(
            sessionId: sessionId,
            providerId: providerId,
            model: model,
            attachments: attachments,
            workspaceRoot: workspaceRoot
        )

        let isSteering = steer && live.activeTurnCount > 0 && live.controller.steersWithoutCancellingPrompt
        if !isSteering {
            live.streamedBuffer = ""
        }
        live.activeTurnCount += 1
        defer { live.activeTurnCount = max(0, live.activeTurnCount - 1) }

        let message = AgentMessage(
            systemPrompt: "",
            userMessage: text,
            resumeSessionID: sessions[sessionId]?.providerSessionID
        )
        try await live.controller.prompt(
            message,
            steeringActivePrompt: isSteering
        )
        return live.streamedBuffer
    }

    private func ensureLiveACPSession(
        sessionId: String,
        providerId: String,
        model: String?,
        attachments: [AgentFileAttachment],
        workspaceRoot: String?
    ) async throws -> LiveACPSession {
        if let existing = liveACPSessions[sessionId] {
            let isLive = await existing.controller.hasLiveProviderSession
            if isLive {
                return existing
            }
            await existing.controller.shutdown()
            existing.eventTask.cancel()
            liveACPSessions.removeValue(forKey: sessionId)
        }

        let workingDir = workspaceRoot ?? engine.layout.stateDirectory.path
        let hub = eventHub
        let mcpExecutable = configuration.providerExecutableOverrides["repoprompt-mcp"]
            ?? DaemonACPSessionHost.resolveDefaultMCPExecutablePath()

        let acpHost = DaemonACPSessionHost(
            applicationVersion: configuration.buildVersion,
            mcpExecutablePath: mcpExecutable,
            allowsModelCatalogPublication: true,
            modelRegistry: engine.acpModelRegistry,
            permissionStore: engine.permissionStore,
            preferenceStore: engine.preferenceStore,
            pidRegistry: engine.pidRegistry,
            onModelsPublished: { publishedProvider, models in
                Task {
                    await hub.publish(
                        topic: "providers.updated",
                        payload: .object([
                            "providerId": .string(publishedProvider.rawValue),
                            "modelCount": .int(models.options.count)
                        ])
                    )
                }
            }
        )

        let (acpProvider, acpProviderID, agentKind, sessionModeID, autoApproveAll, launchPermMode): (
            any ACPAgentProvider,
            ACPProviderID,
            AgentProviderKind,
            String?,
            Bool,
            String?
        ) = try buildACPProvider(
            providerId: providerId,
            acpHost: acpHost
        )

        let runRequest = ACPRunRequest(
            agentKind: agentKind,
            modelString: model,
            workspacePath: workingDir,
            resumeSessionID: sessions[sessionId]?.providerSessionID,
            attachments: attachments,
            taskLabelKind: nil,
            sessionModeID: sessionModeID,
            autoApproveAllToolPermissions: autoApproveAll,
            launchPermissionMode: launchPermMode
        )

        let controller = try ACPAgentSessionController(
            provider: acpProvider,
            runRequest: runRequest,
            host: acpHost,
            allowsProviderProcessLaunchForTesting: configuration.allowsProviderProcessLaunchForTesting
        )

        if acpProviderID == .antigravity {
            controller.updateAntigravityFullAccessAuthority {
                acpHost.allowsAntigravityFullAccess()
            }
        }

        let stream = await controller.currentEventsStream()
        let workspaceId = sessions[sessionId]?.detail.summary.workspaceId
        let eventTask = Task { [weak self] in
            for await event in stream {
                guard let self else { break }
                await handleACPEvent(
                    event,
                    sessionId: sessionId,
                    workspaceId: workspaceId,
                    providerID: acpProviderID,
                    controller: controller
                )
            }
        }

        let live = LiveACPSession(
            providerID: acpProviderID,
            controller: controller,
            host: acpHost,
            eventTask: eventTask
        )
        liveACPSessions[sessionId] = live

        do {
            let bootstrap = try await controller.bootstrap()
            sessions[sessionId]?.providerSessionID = bootstrap.sessionID
            if acpProviderID == .antigravity, let mode = sessionModeID {
                try? await controller.applyAntigravityPermissionMode(
                    mode,
                    yolo: autoApproveAll
                )
            }
            return live
        } catch {
            liveACPSessions.removeValue(forKey: sessionId)
            eventTask.cancel()
            await controller.shutdown()
            throw error
        }
    }

    private func buildACPProvider(
        providerId: String,
        acpHost: DaemonACPSessionHost
    ) throws -> (any ACPAgentProvider, ACPProviderID, AgentProviderKind, String?, Bool, String?) {
        let overrideCommand = configuration.providerExecutableOverrides[providerId]
        let toolNames = ACPDefaultToolNameResolution.current
        let mcpRunning = false // Overridden dynamically when a child carrier endpoint is active.

        switch providerId {
        case "antigravity":
            let level = AntigravityAgentToolPreferences.permissionLevel(
                store: engine.preferenceStore,
                secureStore: engine.permissionStore
            )
            let resolvedCLI: @Sendable () -> String? = {
                overrideCommand ?? AntigravityCLILocator.installedCommand()
            }
            let provider = AntigravityACPAgentProvider(
                executablePath: overrideCommand ?? "agy",
                harnessPath: nil,
                installedRuntime: { nil },
                prepareSessionHome: { try AntigravityACPAgentProvider.defaultSessionHome() },
                toolNames: toolNames,
                installedCLI: resolvedCLI,
                includeRepoPromptMCPServer: mcpRunning
            )
            return (provider, .antigravity, .antigravity, level.rawValue, level == .yolo, nil)

        case "opencode":
            let level = engine.permissionStore.openCodePermissions().permissionLevel()
            let config = OpenCodeAgentConfig(
                commandName: overrideCommand ?? "opencode",
                includeManagedConfigOverlay: false
            )
            let allowsLaunch = configuration.allowsProviderProcessLaunchForTesting
            let launchResolver = OpenCodeACPLaunchResolver(
                launchEnvironmentProvider: { _ in
                    ACPLaunchEnvironment(environment: ProcessInfo.processInfo.environment)
                },
                probeRunner: { launch, config in
                    let processConfig = CLIProcessConfiguration(
                        command: launch.command,
                        allowsProviderProcessLaunchForTesting: allowsLaunch,
                        additionalPaths: [],
                        enableDebugLogging: config.enableDebugLogging,
                        shellLookupMode: .disabled
                    )
                    return try await CLIProcessRunner(config: processConfig).run(
                        args: ["acp", "--help"],
                        stdin: nil,
                        outputMode: .none,
                        timeout: 10,
                        cancelChildOnTaskCancellation: true
                    )
                },
                recordFailure: { _, _ in }
            )
            let provider = OpenCodeACPAgentProvider(
                config: config,
                repoPromptMCPConfiguration: acpHost.repoPromptMCPConfiguration,
                launchResolver: launchResolver,
                toolNames: toolNames,
                prepareManagedOverlay: { _, _, _ in "{}" }
            )
            return (provider, .openCode, .openCode, level.rawValue, level == .fullAccess, nil)

        case "devin":
            let level = engine.permissionStore.devinPermissions().permissionLevel()
            let config = DevinAgentConfig(
                commandName: overrideCommand ?? "devin",
                additionalPathHints: AntigravityCLILocator.defaultAdditionalSearchPaths()
            )
            let launchResolver = DevinACPLaunchResolver(
                launchEnvironmentProvider: { _ in
                    ACPLaunchEnvironment(environment: ProcessInfo.processInfo.environment)
                },
                supplementalPathProvider: { $0 + AntigravityCLILocator.defaultAdditionalSearchPaths() },
                environmentFilter: { env, _ in env },
                failureRecorder: { _, _ in }
            )
            let provider = DevinACPAgentProvider(
                config: config,
                repoPromptMCPConfiguration: acpHost.repoPromptMCPConfiguration,
                launchResolver: launchResolver,
                isolateForeignMCPImports: true,
                toolNames: toolNames,
                permissionArguments: { _ in [] },
                prepareIntegration: { _, _, _, _ in
                    DevinACPAgentProvider.PreparedIntegration(
                        environment: [:],
                        cleanupArtifact: ACPLaunchCleanupArtifact(
                            providerID: .devin,
                            id: UUID(),
                            kind: "daemon_noop"
                        )
                    )
                },
                cleanupIntegration: { _ in }
            )
            return (provider, .devin, .devin, nil, level == .fullApproval, level.cliPermissionMode)

        case "grok-build":
            let level = engine.permissionStore.grokBuildPermissions().permissionLevel()
            let config = GrokBuildAgentConfig(
                commandName: overrideCommand ?? "grok",
                additionalPathHints: AntigravityCLILocator.defaultAdditionalSearchPaths(),
                alwaysApproveTools: level == .fullAccess
            )
            let launchResolver = GrokBuildACPLaunchResolver(
                launchEnvironmentProvider: { _ in
                    ACPLaunchEnvironment(environment: ProcessInfo.processInfo.environment)
                },
                supplementalPathProvider: { $0 + AntigravityCLILocator.defaultAdditionalSearchPaths() },
                environmentFilter: { env, _ in env },
                failureRecorder: { _, _ in }
            )
            let provider = GrokBuildACPAgentProvider(
                config: config,
                repoPromptMCPConfiguration: acpHost.repoPromptMCPConfiguration,
                launchResolver: launchResolver,
                toolNames: toolNames
            )
            return (provider, .grokBuild, .grokBuild, nil, level == .fullAccess, nil)

        case "cursor":
            let level = engine.permissionStore.cursorPermissions().permissionLevel()
            let config = CursorAgentConfig(commandName: overrideCommand ?? "cursor-agent")
            let launchResolver = CursorACPLaunchResolver(
                launchEnvironmentProvider: { _ in
                    ACPLaunchEnvironment(environment: ProcessInfo.processInfo.environment)
                },
                supplementalPathProvider: { $0 + AntigravityCLILocator.defaultAdditionalSearchPaths() },
                probeRunner: { launch, config, timeout, timeoutCleanupPolicy in
                    try await CursorACPLaunchResolver.runProbe(
                        launch: launch,
                        config: config,
                        timeout: timeout,
                        timeoutCleanupPolicy: timeoutCleanupPolicy,
                        environmentFilter: { env, _ in env }
                    )
                },
                failureRecorder: { _, _ in },
                nowProvider: { ProcessInfo.processInfo.systemUptime },
                deadlineWaiter: CursorACPLaunchResolver.defaultDeadlineWaiter,
                aggregateProbeTimeout: 10
            )
            let provider = CursorACPAgentProvider(
                config: config,
                repoPromptMCPConfiguration: acpHost.repoPromptMCPConfiguration,
                launchResolver: launchResolver,
                toolNames: toolNames,
                projectMCPApproval: CursorACPDisabledProjectMCPApproval(stateDirectory: engine.layout.stateDirectory)
            )
            return (provider, .cursor, .cursor, nil, level == .fullAccess, nil)

        case "muse":
            let level = engine.permissionStore.museCodePermissions().permissionLevel()
            let resolvedCLI: @Sendable () -> String? = {
                let environment = ProcessInfo.processInfo.environment
                let additionalPaths = ["~/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
                    + AntigravityCLILocator.defaultAdditionalSearchPaths(environment: environment)
                #if os(Windows)
                    let names = ["muse.exe", "muse.cmd", "muse.bat", "muse"]
                #else
                    let names = ["muse"]
                #endif
                for name in names {
                    let resolved = CommandPathResolver.resolve(
                        name,
                        environment: environment,
                        additionalPaths: additionalPaths,
                        preferredBasenames: ["muse"],
                        shellLookupMode: .disabled
                    )
                    if CommandPathResolver.launchability(of: resolved) == .launchable {
                        return resolved
                    }
                }
                return nil
            }
            let provider = MuseCodeACPAgentProvider(
                executablePath: overrideCommand ?? "muse",
                installedCommand: resolvedCLI,
                toolNames: toolNames
            )
            return (provider, .museCode, .museCode, level.sessionModeID, level.autoApprovesAllToolPermissions, nil)

        default:
            throw DaemonEngineError.invalidParams("Unsupported ACP provider: \(providerId)")
        }
    }

    private func handleACPEvent(
        _ event: NormalizedAgentRuntimeEvent,
        sessionId: String,
        workspaceId: String?,
        providerID: ACPProviderID,
        controller: ACPAgentSessionController
    ) async {
        switch event {
        case let .stream(result):
            if let text = result.text, !text.isEmpty,
               result.type == "content" || result.type == "final_content"
            {
                if result.type == "content" {
                    liveACPSessions[sessionId]?.streamedBuffer += text
                } else if liveACPSessions[sessionId]?.streamedBuffer.isEmpty == true {
                    liveACPSessions[sessionId]?.streamedBuffer = text
                }
                _ = await eventHub.publish(
                    topic: "agent.delta",
                    sessionId: sessionId,
                    workspaceId: workspaceId,
                    payload: .object([
                        "role": .string("assistant"),
                        "text": .string(text)
                    ])
                )
            }
            if let reasoning = result.reasoning, !reasoning.isEmpty {
                _ = await eventHub.publish(
                    topic: "agent.delta",
                    sessionId: sessionId,
                    workspaceId: workspaceId,
                    payload: .object([
                        "role": .string("assistant"),
                        "reasoning": .string(reasoning)
                    ])
                )
            }
            if result.type == "tool_call" || result.type == "tool_result" {
                var payload: [String: DaemonJSONValue] = [
                    "phase": .string(result.type == "tool_call" ? "call" : "result"),
                    "toolName": .string(result.toolName ?? "tool")
                ]
                if let args = result.toolArgs { payload["toolArgs"] = .string(args) }
                if let output = result.toolOutput { payload["toolOutput"] = .string(output) }
                if let isError = result.toolIsError { payload["isError"] = .bool(isError) }
                _ = await eventHub.publish(
                    topic: "agent.tool",
                    sessionId: sessionId,
                    workspaceId: workspaceId,
                    payload: .object(payload)
                )
            }

        case let .approvalRequested(request):
            let requestID = request.requestID.displayValue
            let payload: [String: DaemonJSONValue] = [
                "requestId": .string(requestID),
                "providerId": .string(providerID.rawValue),
                "method": .string(request.method),
                "title": .string(request.title),
                "reason": request.reason.map(DaemonJSONValue.string) ?? .null,
                "command": request.command.map(DaemonJSONValue.string) ?? .null,
                "scope": .string("one_time")
            ]
            let timeout = configuration.interactionTimeoutSeconds
            let coordinator = interactionCoordinator
            let hub = eventHub
            Task {
                let resolution = await coordinator.requestInteraction(
                    interactionId: requestID,
                    kind: "tool_approval",
                    sessionId: sessionId,
                    timeoutSeconds: timeout,
                    payload: .object(payload),
                    eventHub: hub
                )
                // Enforce strict .oneTime approvals for Antigravity and all ACP providers.
                let decision = Self.mapInteractionResolutionToApprovalDecision(
                    resolution,
                    enforceStrictOneTime: true
                )
                await controller.respondToPermissionRequest(id: requestID, decision: decision)
            }

        case .approvalCancelled, .terminal:
            break
        }
    }

    // MARK: - 3. Claude (`ClaudeNativeProcessSessionController`)

    private func executeClaudeTurn(
        sessionId: String,
        text: String,
        model: String?,
        workspaceRoot: String?
    ) async throws -> String {
        try ProviderProcessLaunchPolicy.check(allowsLaunchInTests: configuration.allowsProviderProcessLaunchForTesting)
        #if os(Windows)
            throw DaemonEngineError.readFailed("Claude native process session controller requires a POSIX host.")
        #else
            let live = try await ensureLiveClaudeSession(
                sessionId: sessionId,
                model: model,
                workspaceRoot: workspaceRoot
            )
            live.streamedBuffer = ""
            let turnID = try await live.controller.sendUserMessage(text)
            return try await withCheckedThrowingContinuation { continuation in
                live.turnWaiters[turnID] = continuation
            }
        #endif
    }

    #if !os(Windows)
        private func ensureLiveClaudeSession(
            sessionId: String,
            model: String?,
            workspaceRoot: String?
        ) async throws -> LiveClaudeSession {
            if let existing = liveClaudeSessions[sessionId], await existing.controller.hasActiveSession {
                return existing
            }
            let permissionMode = engine.permissionStore.claudePermissions().permissionMode()
            let config = ClaudeCodeAgentConfig(
                commandName: configuration.providerExecutableOverrides["claude"] ?? "claude",
                additionalPathHints: AntigravityCLILocator.defaultAdditionalSearchPaths(),
                modelString: model,
                runtimeVariant: sessions[sessionId]?.claudeVariant ?? .standard,
                enableDebugLogging: false,
                sdkConnectTimeoutSeconds: 30,
                sdkRelaunchMaxAttempts: 1,
                permissionMode: permissionMode,
                allowNativeBashTool: permissionMode != "plan",
                toolContext: .agentRun,
                disallowedBuiltInTools: [],
                mcpStrictMode: false,
                toolSearchEnabled: false,
                effortLevel: nil
            )
            let mcpExecutable = configuration.providerExecutableOverrides["repoprompt-mcp"]
                ?? DaemonACPSessionHost.resolveDefaultMCPExecutablePath()
            let host = DaemonClaudeSessionHost(
                pidRegistry: engine.pidRegistry,
                mcpRunningCheck: { [engine] in await engine.isMCPRunning() },
                stateDirectory: engine.layout.stateDirectory,
                mcpExecutablePath: mcpExecutable
            )
            let runID = sessions[sessionId]?.uuid ?? UUID()
            let controller = ClaudeNativeProcessSessionController(
                host: host,
                runID: runID,
                tabID: runID,
                windowID: 0,
                workspacePath: workspaceRoot,
                config: config,
                environmentResolver: DaemonClaudeEnvironmentResolver()
            )
            let stream = await controller.events
            let workspaceId = sessions[sessionId]?.detail.summary.workspaceId
            let eventTask = Task { [weak self] in
                for await event in stream {
                    guard let self else { break }
                    await handleClaudeEvent(event, sessionId: sessionId, workspaceId: workspaceId, controller: controller)
                }
            }
            let live = LiveClaudeSession(controller: controller, eventTask: eventTask)
            liveClaudeSessions[sessionId] = live

            let ref = try await controller.startOrResume(
                existingSessionID: sessions[sessionId]?.providerSessionID,
                model: model,
                effortLevel: nil as NativeAgentRuntimeEffortLevel?,
                systemPromptOverride: nil as String?
            )
            if let sid = ref.sessionID {
                sessions[sessionId]?.providerSessionID = sid
            }
            return live
        }

        private func handleClaudeEvent(
            _ event: NativeAgentRuntimeEvent,
            sessionId: String,
            workspaceId: String?,
            controller: ClaudeNativeProcessSessionController
        ) async {
            switch event {
            case let .stream(result):
                if let text = result.text, !text.isEmpty, result.type == "content" || result.type == "final_content" {
                    if result.type == "content" {
                        liveClaudeSessions[sessionId]?.streamedBuffer += text
                    } else if liveClaudeSessions[sessionId]?.streamedBuffer.isEmpty == true {
                        liveClaudeSessions[sessionId]?.streamedBuffer = text
                    }
                    _ = await eventHub.publish(
                        topic: "agent.delta",
                        sessionId: sessionId,
                        workspaceId: workspaceId,
                        payload: .object(["role": .string("assistant"), "text": .string(text)])
                    )
                }
            case let .approvalRequest(request):
                let requestID = request.requestID.displayValue
                let timeout = configuration.interactionTimeoutSeconds
                let coordinator = interactionCoordinator
                let hub = eventHub
                Task {
                    let resolution = await coordinator.requestInteraction(
                        interactionId: requestID,
                        kind: "tool_approval",
                        sessionId: sessionId,
                        timeoutSeconds: timeout,
                        payload: .object([
                            "requestId": .string(requestID),
                            "method": .string(request.method),
                            "title": .string(request.title)
                        ]),
                        eventHub: hub
                    )
                    let decision = Self.mapInteractionResolutionToApprovalDecision(resolution, enforceStrictOneTime: false)
                    await controller.respondToPermissionRequest(id: requestID, decision: decision)
                }
            case let .turnCompleted(turnID, status):
                guard let live = liveClaudeSessions[sessionId] else { return }
                let output = live.streamedBuffer
                if let waiter = live.turnWaiters.removeValue(forKey: turnID) {
                    switch status {
                    case .completed: waiter.resume(returning: output)
                    case .cancelled: waiter.resume(throwing: CancellationError())
                    case .failed, .claudeSizeFailure: waiter.resume(throwing: DaemonEngineError.readFailed("Claude turn failed"))
                    }
                }
            case let .turnsCompleted(turnIDs, status):
                guard let live = liveClaudeSessions[sessionId] else { return }
                let output = live.streamedBuffer
                for turnID in turnIDs {
                    if let waiter = live.turnWaiters.removeValue(forKey: turnID) {
                        switch status {
                        case .completed: waiter.resume(returning: output)
                        case .cancelled: waiter.resume(throwing: CancellationError())
                        case .failed, .claudeSizeFailure: waiter.resume(throwing: DaemonEngineError.readFailed("Claude turn failed"))
                        }
                    }
                }
            case let .error(msg):
                guard let live = liveClaudeSessions[sessionId] else { return }
                let waiters = live.turnWaiters
                live.turnWaiters.removeAll()
                for (_, waiter) in waiters {
                    waiter.resume(throwing: DaemonEngineError.readFailed(msg))
                }
            case .rateLimit, .runtimeInit, .approvalCancelled, .providerTurnStarted:
                break
            }
        }
    #endif

    // MARK: - 4. Codex (`CodexAppServerClient`)

    private func executeCodexTurn(
        sessionId: String,
        text: String,
        model: String?,
        workspaceRoot: String?
    ) async throws -> String {
        try ProviderProcessLaunchPolicy.check(allowsLaunchInTests: configuration.allowsProviderProcessLaunchForTesting)
        #if os(Windows)
            throw DaemonEngineError.readFailed("Codex app-server client requires a POSIX host.")
        #else
            let client: CodexAppServerClient
            if let existing = liveCodexClients[sessionId] {
                client = existing
            } else {
                let pidRegistry = engine.pidRegistry
                let registrar = CodexAppServerClient.ExpectedAgentPIDRegistrar(
                    register: { pid, clientName, runID in
                        await pidRegistry.register(pid: PlatformProcessID(rawValue: Int64(pid)), clientName: clientName, runID: runID)
                    },
                    clear: { pid, clientName, runID in
                        await pidRegistry.clear(pid: PlatformProcessID(rawValue: Int64(pid)), clientName: clientName, runID: runID)
                    }
                )
                client = CodexAppServerClient(
                    launchHost: DaemonCodexLaunchHost(
                        applicationVersion: configuration.buildVersion,
                        stateDirectory: engine.layout.stateDirectory
                    ),
                    provisionsRepoPromptMCPOnStart: false,
                    expectedAgentPIDRegistrar: registrar
                )
                liveCodexClients[sessionId] = client
            }

            try await client.startIfNeeded()
            let cwd = workspaceRoot ?? engine.layout.stateDirectory.path
            let threadID: String
            if let existingThread = sessions[sessionId]?.providerSessionID {
                threadID = existingThread
            } else {
                let id = try await client.daemonStartThread(cwd: cwd, model: model)
                threadID = id
                sessions[sessionId]?.providerSessionID = id
            }

            let notifications = await client.subscribeNotifications()
            let hub = eventHub
            let workspaceId = sessions[sessionId]?.detail.summary.workspaceId
            try await client.daemonStartTurn(threadID: threadID, cwd: cwd, text: text)

            var buffer = ""
            for await note in notifications {
                if note.method == "item/agentMessage/delta",
                   case let .string(delta)? = note.params["delta"], !delta.isEmpty
                {
                    buffer += delta
                    _ = await hub.publish(
                        topic: "agent.delta",
                        sessionId: sessionId,
                        workspaceId: workspaceId,
                        payload: .object(["role": .string("assistant"), "text": .string(delta)])
                    )
                } else if note.method == "turn/completed" {
                    break
                }
            }
            return buffer
        #endif
    }

    // MARK: - 5. HTTP & Oracle (`RepoPromptHTTPProviders`)

    private func executeHTTPTurn(
        sessionId: String,
        providerId: String,
        text: String,
        systemPrompt: String = "You are a helpful coding assistant.",
        model: String?,
        eventTopic: String
    ) async throws -> String {
        let credential = await engine.resolveCredentialValue(providerID: providerId)
        guard let credential, !credential.isEmpty else {
            throw DaemonEngineError.invalidParams("Provider '\(providerId)' is not configured. Add an API key in Settings.")
        }

        let aiMessage = RepoPromptDomainRuntime.AIMessage(systemPrompt: systemPrompt, userMessage: text)
        let resolvedModelID = model ?? Self.defaultHTTPModelID(for: providerId)
        let aiModel: AIModel = switch providerId {
        case "anthropic": .anthropicCustom(name: resolvedModelID)
        case "openrouter": .openrouterCustom(name: resolvedModelID)
        case "gemini": .geminiCustom(name: resolvedModelID)
        case "deepseek": .deepseekCustom(name: resolvedModelID)
        case "groq": .groqCustom(name: resolvedModelID)
        case "fireworks": .fireworksCustom(name: resolvedModelID)
        case "grok": .grokCustom(name: resolvedModelID)
        case "zai": .zaiCustom(name: resolvedModelID)
        case "openai": .openaiCustom(name: resolvedModelID)
        default: .customProviderUser(name: resolvedModelID)
        }
        let provider: any AIProvider

        switch providerId {
        case "anthropic":
            provider = AnthropicProvider(apiKey: credential, host: DaemonAnthropicHTTPHost())
        case "openrouter":
            provider = OpenRouterProvider(apiKey: credential, host: DaemonOpenRouterHTTPHost())
        default:
            let baseURL = Self.defaultOpenAICompatibleBaseURL(for: providerId, credentialValue: credential)
            let apiKey = providerId == "ollama" ? "" : credential
            provider = CustomOpenAIProvider(
                host: DaemonCustomOpenAIHTTPHost(),
                baseURL: baseURL,
                apiKey: apiKey,
                defaultModel: resolvedModelID
            )
        }

        let stream = try await provider.streamMessage(aiMessage, model: aiModel)
        var accumulated = ""
        let workspaceId = sessions[sessionId]?.detail.summary.workspaceId
        for try await chunk in stream {
            if let piece = chunk.text, !piece.isEmpty {
                accumulated += piece
                _ = await eventHub.publish(
                    topic: eventTopic,
                    sessionId: sessionId,
                    workspaceId: workspaceId,
                    payload: .object([
                        "role": .string("assistant"),
                        "text": .string(piece)
                    ])
                )
            }
            if chunk.type == "message_stop" {
                break
            }
        }
        return accumulated
    }

    // MARK: - Approval Decision Mapping (Fail-Closed)

    private static func mapInteractionResolutionToApprovalDecision(
        _ resolution: DaemonInteractionResolution,
        enforceStrictOneTime: Bool
    ) -> AgentApprovalDecision {
        guard case let .responded(decision, _) = resolution else {
            // Timeout, disconnect, session cancellation, or zero subscribers MUST fail closed.
            return .cancel
        }
        if let obj = decision.objectValue {
            if let approved = obj["approved"]?.boolValue {
                if approved {
                    if !enforceStrictOneTime, obj["scope"]?.stringValue == "session" {
                        return .acceptForSession
                    }
                    return .accept
                }
                return .decline
            }
            if let confirmed = obj["confirmed"]?.boolValue {
                return confirmed ? .accept : .decline
            }
            if let choice = obj["decision"]?.stringValue?.lowercased() {
                switch choice {
                case "accept", "allow", "allow_once", "approve":
                    return .accept
                case "accept_for_session", "allow_session":
                    return enforceStrictOneTime ? .accept : .acceptForSession
                case "decline", "deny", "reject", "reject_once":
                    return .decline
                default:
                    return .cancel
                }
            }
        }
        if let boolVal = decision.boolValue {
            return boolVal ? .accept : .decline
        }
        return .cancel
    }

    private static func defaultHTTPModelID(for providerId: String) -> String {
        switch providerId {
        case "anthropic": "claude-sonnet-4-5"
        case "openrouter": "openai/gpt-4o"
        case "gemini": "gemini-2.5-pro"
        case "deepseek": "deepseek-chat"
        case "groq": "llama-3.3-70b-versatile"
        case "fireworks": "accounts/fireworks/models/llama-v3p3-70b-instruct"
        case "grok": "grok-3"
        case "zai": "glm-4.5"
        case "ollama": "llama3.2"
        default: "gpt-4o"
        }
    }

    private static func defaultOpenAICompatibleBaseURL(for providerId: String, credentialValue: String) -> String {
        switch providerId {
        case "openai": "https://api.openai.com/v1"
        case "gemini": "https://generativelanguage.googleapis.com/v1beta/openai"
        case "deepseek": "https://api.deepseek.com/v1"
        case "groq": "https://api.groq.com/openai/v1"
        case "fireworks": "https://api.fireworks.ai/inference/v1"
        case "grok": "https://api.x.ai/v1"
        case "zai": "https://api.z.ai/api/paas/v4"
        case "ollama":
            credentialValue.hasPrefix("http") ? credentialValue : "http://127.0.0.1:11434/v1"
        default:
            ProcessInfo.processInfo.environment["CUSTOM_OPENAI_BASE_URL"] ?? "https://api.openai.com/v1"
        }
    }
}

private struct CursorACPDisabledProjectMCPApproval: CursorACPProjectMCPApproval {
    let stateDirectory: URL
    var cleanupArtifactKind: String { "cursor_daemon_noop" }

    func cursorDataDirectoryURL(workingDirectory _: String, environment _: [String: String]) -> URL {
        stateDirectory.appendingPathComponent("CursorData", isDirectory: true)
    }

    func prepareProjectMCPApproval(
        workingDirectory _: String,
        cursorDataDirectory _: URL,
        repoPromptMCPConfiguration _: RepoPromptMCPServerConfiguration,
        cleanupAfterRun _: Bool
    ) throws -> ACPLaunchCleanupArtifact? {
        nil
    }

    func cleanupProjectMCPApproval(leaseID _: UUID) {}
}

#if !os(Windows)
    private extension CodexAppServerClient {
        func daemonStartThread(cwd: String, model: String?) async throws -> String {
            var params: [String: Any] = ["cwd": cwd]
            if let model, !model.isEmpty {
                params["model"] = model
            }
            let response = try await request(method: "thread/start", params: params)
            guard let thread = response["thread"] as? [String: Any],
                  let id = thread["id"] as? String
            else {
                throw DaemonEngineError.readFailed("Codex thread/start did not return a thread id.")
            }
            return id
        }

        func daemonStartTurn(threadID: String, cwd: String, text: String) async throws {
            let params: [String: Any] = [
                "threadId": threadID,
                "cwd": cwd,
                "input": [["type": "text", "text": text]]
            ]
            _ = try await request(method: "turn/start", params: params)
        }
    }
#endif
