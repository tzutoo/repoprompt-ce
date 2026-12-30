import Foundation
import RepoPromptACPProviders
import RepoPromptAIContracts
import RepoPromptDomainRuntime
import RepoPromptPlatform
import RepoPromptProcess
import RepoPromptSettingsCore

/// App-free `ACPAgentSessionHost` implementation for `RepoPromptDaemonCore`.
///
/// Implements all 22 requirements of `ACPAgentSessionHost` (plus DEBUG diagnostics)
/// without Apple-only frameworks, app bundle lookups, or app-singleton network managers:
/// - Injects `repoprompt-mcp` via `DomainChildLaunchCarrier` environment variables
///   (triggering `DirectHeadlessChildBridge.run()` without inventing custom CLI flags).
/// - Validates injected MCP commands via `CommandPathResolver` and `ExecutableFileIdentity`.
/// - Reads fail-closed permissions from `AgentPermissionSecureStore` and model defaults from `AgentModelDefaults`.
/// - Publishes discovered ACP model snapshots to `AgentACPModelRegistry` and notifies observers.
package final class DaemonACPSessionHost: ACPAgentSessionHost, @unchecked Sendable {
    package typealias CarrierProvider = @Sendable () -> DomainChildLaunchCarrier?
    package typealias ModelsPublishedHandler = @Sendable (ACPProviderID, ACPDiscoveredSessionModels) -> Void
    package typealias FinishResourcesHandler = @Sendable () async -> Void
    package typealias RoutingEventSink = @Sendable (UUID, String, [String: String]) async -> Void

    package let applicationVersion: String
    private let mcpExecutablePath: String
    private let mcpServerName: String
    private let allowsModelCatalogPublication: Bool
    private let modelRegistry: AgentACPModelRegistry
    private let permissionStore: AgentPermissionSecureStore?
    private let preferenceStore: (any ProviderPreferenceBackingStore)?
    private let pidRegistry: DaemonExpectedAgentPIDRegistry
    private let carrierProvider: CarrierProvider
    private let removedNamesProvider: ProviderEnvironmentFiltering.RemovedNamesProvider
    private let onModelsPublished: ModelsPublishedHandler?
    private let onFinishResources: FinishResourcesHandler?
    private let routingEventSink: RoutingEventSink?
    private let trackedPIDsLock = NSLock()
    private var trackedRegistrations: Set<DaemonExpectedAgentPIDRegistry.Registration> = []

    package init(
        applicationVersion: String = "0.0.0-dev",
        mcpExecutablePath: String? = nil,
        mcpServerName: String = RepoPromptMCPServerConfiguration.defaultServerName,
        allowsModelCatalogPublication: Bool = true,
        modelRegistry: AgentACPModelRegistry = DaemonACPSessionHost.makeInMemoryModelRegistry(),
        permissionStore: AgentPermissionSecureStore? = nil,
        preferenceStore: (any ProviderPreferenceBackingStore)? = nil,
        pidRegistry: DaemonExpectedAgentPIDRegistry = DaemonExpectedAgentPIDRegistry(),
        carrierProvider: @escaping CarrierProvider = { DomainChildLaunchContext.current },
        removedNamesProvider: @escaping ProviderEnvironmentFiltering.RemovedNamesProvider = { _ in [] },
        onModelsPublished: ModelsPublishedHandler? = nil,
        onFinishResources: FinishResourcesHandler? = nil,
        routingEventSink: RoutingEventSink? = nil
    ) {
        self.applicationVersion = applicationVersion
        self.mcpExecutablePath = mcpExecutablePath ?? Self.resolveDefaultMCPExecutablePath()
        self.mcpServerName = mcpServerName
        self.allowsModelCatalogPublication = allowsModelCatalogPublication
        self.modelRegistry = modelRegistry
        self.permissionStore = permissionStore
        self.preferenceStore = preferenceStore
        self.pidRegistry = pidRegistry
        self.carrierProvider = carrierProvider
        self.removedNamesProvider = removedNamesProvider
        self.onModelsPublished = onModelsPublished
        self.onFinishResources = onFinishResources
        self.routingEventSink = routingEventSink
    }

    package static func makeInMemoryModelRegistry() -> AgentACPModelRegistry {
        AgentACPModelRegistry(
            dependencies: .init(
                loadAll: { [:] },
                load: { _ in nil },
                save: { _, _ in },
                remove: { _ in },
                invalidate: { _ in }
            )
        )
    }

    /// Resolves the `repoprompt-mcp` command without relying on an app bundle.
    package static func resolveDefaultMCPExecutablePath(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String {
        if let argv0 = CommandLine.arguments.first,
           !argv0.isEmpty
        {
            let executableName = URL(fileURLWithPath: argv0).lastPathComponent.lowercased()
            if executableName == "repoprompt-mcp" || executableName == "repoprompt-mcp.exe",
               CommandPathResolver.launchability(of: argv0) == .launchable
            {
                return argv0
            }
        }
        #if os(Windows)
            let candidates = ["repoprompt-mcp.exe", "repoprompt-mcp"]
        #else
            let candidates = ["repoprompt-mcp"]
        #endif
        for candidate in candidates {
            let resolved = CommandPathResolver.resolve(
                candidate,
                environment: environment,
                additionalPaths: ["/usr/local/bin", "/opt/homebrew/bin", "~/.local/bin"],
                preferredBasenames: [candidate],
                shellLookupMode: .disabled
            )
            if CommandPathResolver.launchability(of: resolved) == .launchable {
                return resolved
            }
        }
        return "repoprompt-mcp"
    }

    // MARK: - Antigravity Permission Posture (Fail-Closed)

    package func antigravityPermissionLevel() -> AntigravityPermissionLevel {
        AntigravityAgentToolPreferences.permissionLevel(
            store: preferenceStore,
            secureStore: permissionStore
        )
    }

    /// True only when `.yolo` has been explicitly persisted in `AgentPermissionSecureStore`
    /// (or the injected preference store when secure storage is omitted). Always fails closed
    /// to `false` (`.autoEdit`) otherwise.
    package func allowsAntigravityFullAccess() -> Bool {
        antigravityPermissionLevel() == .yolo
    }

    // MARK: - ACPAgentSessionHost

    package var repoPromptMCPConfiguration: RepoPromptMCPServerConfiguration {
        let carrier = activeCarrier()
        return RepoPromptMCPServerConfiguration(
            name: mcpServerName,
            command: mcpExecutablePath,
            args: [],
            env: DomainChildLaunchEnvironmentBridge.environmentEntries(for: carrier)
        )
    }

    package func preflightInjectedMCPServers(in configuration: ACPSessionConfiguration) throws {
        try ACPMCPServerPreflight.preflight(
            in: configuration,
            verifyTrustedIdentity: true
        )
    }

    package func preflightInjectedMCPServers(
        in configuration: ACPSessionConfiguration,
        environment: [String: String]
    ) throws {
        try ACPMCPServerPreflight.preflight(
            in: configuration,
            environment: environment,
            verifyTrustedIdentity: true,
            shellLookupMode: .disabled
        )
    }

    package var cursorAutoModelRaw: String {
        AgentModelDefaults.cursorAutoRawValue
    }

    package func mcpClientNameHint(for kind: AgentProviderKind) -> String? {
        switch kind {
        case .claudeCode, .claudeCodeGLM, .kimiCode, .customClaudeCompatible:
            AgentProviderKind.claudeMCPClientID
        case .codexExec:
            AgentProviderKind.codexMCPClientID
        case .openCode:
            AgentProviderKind.openCodeMCPClientID
        case .cursor:
            AgentProviderKind.cursorMCPClientID
        case .grokBuild:
            "grok-shell-\(RepoPromptMCPServerConfiguration.grokBuildRuntimeServerName)"
        case .piAgent:
            "pi"
        case .antigravity:
            "antigravity-client"
        case .devin:
            AgentProviderKind.devinMCPClientID
        case .museCode:
            // Muse's ACP agentInfo name is "muse"; it does not currently connect
            // editor-supplied MCP servers, so this is a forward-looking hint only.
            "muse"
        }
    }

    package func displayName(for kind: AgentProviderKind) -> String {
        switch kind {
        case .claudeCode:
            "Claude Code"
        case .codexExec:
            "Codex CLI"
        case .openCode:
            "OpenCode"
        case .cursor:
            "Cursor CLI"
        case .grokBuild:
            "Grok Build"
        case .piAgent:
            "pi"
        case .antigravity:
            "Google Antigravity"
        case .devin:
            "Devin CLI"
        case .museCode:
            "Muse Code"
        case .claudeCodeGLM:
            "GLM"
        case .kimiCode:
            "Kimi Code"
        case .customClaudeCompatible:
            "Custom Claude-Compatible"
        }
    }

    package func normalizedModelParameterSelections(
        _ selections: [ACPModelParameterSelection]
    ) -> [ACPModelParameterSelection] {
        ACPModelParameterSelection.normalized(selections)
    }

    package func canonicalParameterModelRaw(_ raw: String, providerID: ACPProviderID) -> String {
        ACPModelParameterIdentity.canonicalBaseModelRaw(raw, providerID: providerID)
    }

    package func parameterIdentityMatches(
        _ selection: ACPModelParameterSelection,
        providerID: ACPProviderID,
        baseModelRaw: String,
        kind: ACPModelParameterKind
    ) -> Bool {
        selection.identity == ACPModelParameterIdentity(
            providerID: providerID,
            baseModelRaw: baseModelRaw,
            kind: kind
        )
    }

    package func recognizedDevinPermissionMode(_ mode: String?) -> Bool {
        DevinPermissionLevel.isRecognizedCLIPermissionMode(mode)
    }

    package func normalizedDevinPermissionMode(_ mode: String?) -> String? {
        DevinPermissionLevel.from(cliPermissionMode: mode).cliPermissionMode
    }

    package func devinThinkingSelection(for model: String) -> ACPDevinThinkingSelection? {
        guard let entry = modelRegistry.currentDevinCatalog().entry(matching: model),
              let thinking = entry.thinking
        else {
            return nil
        }
        return ACPDevinThinkingSelection(
            advertisedModelRaw: entry.advertisedModelRaw,
            configID: thinking.configID,
            choiceRaw: thinking.choiceRaw
        )
    }

    package func grokDecomposition(raw: String, options: [AgentModelOption]) -> ACPGrokModelDecomposition? {
        guard let result = GrokBuildModelSpecifier.decompose(raw: raw, options: options) else { return nil }
        return ACPGrokModelDecomposition(base: result.base, explicitEffort: result.explicitEffort)
    }

    package func grokCompoundRaw(base: String, effort: CodexReasoningEffort?) -> String {
        GrokBuildModelSpecifier(baseModel: base, reasoningEffort: effort).compoundRaw
    }

    package func resolvedModelSnapshot(for providerID: ACPProviderID) -> ACPDiscoveredSessionModels? {
        modelRegistry.resolvedSnapshot(for: providerID)
    }

    package func publishDiscoveredModels(_ models: ACPDiscoveredSessionModels, for providerID: ACPProviderID) {
        guard allowsModelCatalogPublication else { return }
        let updated = modelRegistry.updateDiscoveredModels(models, for: providerID)
        if updated {
            onModelsPublished?(providerID, models)
        }
    }

    package func filterEnvironment(
        _ environment: [String: String],
        launchConfiguration: ACPLaunchConfiguration,
        kind: AgentProviderKind
    ) async -> [String: String] {
        await ProviderEnvironmentFiltering.filterACP(
            environment,
            launchConfiguration: launchConfiguration,
            for: kind,
            removedNamesProvider: removedNamesProvider
        )
    }

    package func mergingCurrentCarrier(into environment: [String: String]) -> [String: String] {
        DomainChildLaunchEnvironmentBridge.mergingCarrier(activeCarrier(), into: environment)
    }

    package func registerExpectedAgentPID(_ pid: Int32, clientName: String, runID: UUID?) async {
        let registration = DaemonExpectedAgentPIDRegistry.Registration(
            pid: PlatformProcessID(rawValue: Int64(pid)),
            clientName: clientName,
            runID: runID
        )
        trackedPIDsLock.withLock {
            _ = trackedRegistrations.insert(registration)
        }
        await pidRegistry.register(
            pid: registration.pid,
            clientName: clientName,
            runID: runID
        )
    }

    package func clearExpectedAgentPID(_ pid: Int32, clientName: String, runID: UUID?) async {
        let registration = DaemonExpectedAgentPIDRegistry.Registration(
            pid: PlatformProcessID(rawValue: Int64(pid)),
            clientName: clientName,
            runID: runID
        )
        trackedPIDsLock.withLock {
            _ = trackedRegistrations.remove(registration)
        }
        await pidRegistry.clear(
            pid: registration.pid,
            clientName: clientName,
            runID: runID
        )
    }

    package func finishControllerResources() async {
        let remaining = trackedPIDsLock.withLock { () -> [DaemonExpectedAgentPIDRegistry.Registration] in
            let snapshot = Array(trackedRegistrations)
            trackedRegistrations.removeAll()
            return snapshot
        }
        for entry in remaining {
            await pidRegistry.clear(
                pid: entry.pid,
                clientName: entry.clientName,
                runID: entry.runID
            )
        }
        await onFinishResources?()
    }

    package func permissionIsAutoSelectable(optionID: String?, providerID: ACPProviderID) -> Bool {
        ACPPermissionOptionPolicy.isAutoSelectable(optionID: optionID, for: providerID)
    }

    package func permissionOneTimeAllow(
        options: [(optionID: String, kind: String)],
        providerID: ACPProviderID
    ) -> String? {
        ACPPermissionOptionPolicy.overseerOneTimeAllowOptionID(options: options, providerID: providerID)
    }

    package func permissionOneTimeReject(
        options: [(optionID: String, kind: String)]
    ) -> String? {
        ACPPermissionOptionPolicy.overseerOneTimeRejectOptionID(options: options)
    }

    #if DEBUG
        package func diagnosticErrorKind(_ error: Error) -> String {
            if error is ExecutableFileIdentityError { return "executable_identity" }
            if error is CursorACPLaunchResolutionError || error is OpenCodeACPLaunchResolutionError { return "launch_resolution" }
            if error is CLIProcessRunnerError { return "process_runner" }
            if error is CancellationError { return "cancelled" }
            return "other"
        }

        package func recordRunRoutingEvent(runID: UUID, event: String, fields: [String: String]) async {
            await routingEventSink?(runID, event, fields)
        }
    #endif

    // MARK: - Helpers

    private func activeCarrier() -> DomainChildLaunchCarrier? {
        DomainChildLaunchContext.current ?? carrierProvider()
    }
}
