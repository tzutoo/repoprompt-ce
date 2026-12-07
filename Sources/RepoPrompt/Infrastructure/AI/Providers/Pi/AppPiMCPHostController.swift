import Foundation
import RepoPromptAIContracts
import RepoPromptDomainRuntime
import RepoPromptPiRuntime
import RepoPromptPlatform
import RepoPromptSettingsCore

/// Instance-scoped macOS app adapter bridging `RepoPromptPiRuntime` to
/// `ServerNetworkManager` and `RepoPromptMCPServerConfiguration.repoPrompt`.
struct AppPiMCPHostController: PiMCPHostControlling {
    private let registerPID: @Sendable (pid_t, String, UUID) async -> Void
    private let clearPID: @Sendable (pid_t, String, UUID) async -> Void

    init(expectedPID: HeadlessExpectedPIDCallbacks = .live) {
        registerPID = expectedPID.register
        clearPID = expectedPID.clear
    }

    func isMCPServerRunning() async -> Bool {
        await ServerNetworkManager.shared.isRunning()
    }

    func registerExpectedAgentPID(_ pid: PlatformProcessID, clientName: String, runID: UUID) async {
        await registerPID(pid_t(pid.rawValue), clientName, runID)
    }

    func clearExpectedAgentPID(_ pid: PlatformProcessID, clientName: String, runID: UUID) async {
        await clearPID(pid_t(pid.rawValue), clientName, runID)
    }

    func repoPromptMCPConfiguration(for runID: UUID, clientName: String) async -> RepoPromptMCPServerConfiguration? {
        _ = runID
        _ = clientName
        return RepoPromptMCPServerConfiguration.repoPrompt
    }
}

/// Instance-scoped macOS app adapter bridging `PiExecAgentProvider` MCP tool tracking
/// to `AgentToolTrackingController`.
final class AppPiHeadlessToolEventObserver: PiHeadlessToolEventObserving, @unchecked Sendable {
    private let controller = AgentToolTrackingController()

    func startTracking(
        runID: UUID,
        clientNameHint: String,
        continuation: AsyncThrowingStream<RepoPromptDomainRuntime.AIStreamResult, Error>.Continuation
    ) async {
        controller.startTracking(
            runID: runID,
            clientNameHint: clientNameHint,
            continuation: continuation
        )
    }

    func stopTracking() async {
        await controller.stopTracking()
    }
}

// MARK: - macOS App UserDefaults Compatibility Overloads for PiAgentToolPreferences

extension PiAgentToolPreferences {
    static func permissionLevel(
        defaults: UserDefaults = .standard,
        secureStore: AgentPermissionSecureStore? = nil
    ) -> PermissionLevel {
        let resolvedStore = resolvedSecureStore(defaults: defaults, secureStore: secureStore)
        return permissionLevel(
            store: UserDefaultsProviderPreferenceStore(defaults: defaults),
            secureStore: resolvedStore
        )
    }

    static func setPermissionLevel(
        _ level: PermissionLevel,
        defaults: UserDefaults = .standard,
        secureStore: AgentPermissionSecureStore? = nil
    ) {
        let resolvedStore = resolvedSecureStore(defaults: defaults, secureStore: secureStore)
        setPermissionLevel(
            level,
            store: UserDefaultsProviderPreferenceStore(defaults: defaults),
            secureStore: resolvedStore
        )
    }

    static func lastUsedThinkingEffort(defaults: UserDefaults = .standard) -> CodexReasoningEffort? {
        lastUsedThinkingEffort(store: UserDefaultsProviderPreferenceStore(defaults: defaults))
    }

    static func lastUsedThinkingEffort(
        forModelRaw modelRaw: String?,
        defaults: UserDefaults = .standard
    ) -> CodexReasoningEffort? {
        lastUsedThinkingEffort(
            forModelRaw: modelRaw,
            store: UserDefaultsProviderPreferenceStore(defaults: defaults)
        )
    }

    static func setLastUsedThinkingEffort(
        _ effort: CodexReasoningEffort?,
        forModelRaw modelRaw: String? = nil,
        defaults: UserDefaults = .standard
    ) {
        setLastUsedThinkingEffort(
            effort,
            forModelRaw: modelRaw,
            store: UserDefaultsProviderPreferenceStore(defaults: defaults)
        )
    }

    private static func resolvedSecureStore(
        defaults: UserDefaults,
        secureStore: AgentPermissionSecureStore?
    ) -> AgentPermissionSecureStore? {
        if let secureStore {
            return secureStore
        }
        return defaults === UserDefaults.standard ? AgentPermissionSecureStore.shared : nil
    }
}
