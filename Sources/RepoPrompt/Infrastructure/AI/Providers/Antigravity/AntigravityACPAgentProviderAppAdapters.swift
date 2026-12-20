import Foundation
import RepoPromptACPProviders
import RepoPromptAgentProviderContracts
import RepoPromptAIContracts
import RepoPromptDomainRuntime
import RepoPromptProcess
import RepoPromptSettingsCore

typealias AntigravityCLILocator = RepoPromptACPProviders.AntigravityCLILocator
typealias AntigravityTemporaryWorkspace = RepoPromptACPProviders.AntigravityTemporaryWorkspace
typealias AntigravityAgentToolPreferences = RepoPromptACPProviders.AntigravityAgentToolPreferences
typealias AntigravityACPControllerModelDiscoveryClient = RepoPromptACPProviders.AntigravityACPControllerModelDiscoveryClient
typealias AntigravityACPHeadlessAgentProvider = RepoPromptACPProviders.AntigravityACPHeadlessAgentProvider
typealias AntigravityChatProvider = RepoPromptACPProviders.AntigravityChatProvider

extension AntigravityACPAgentProvider {
    init(
        executablePath: String = "agy_acp_server.par",
        harnessPath: String? = nil,
        operation: Operation = .agentMode
    ) {
        self.init(
            executablePath: executablePath,
            harnessPath: harnessPath,
            installedRuntime: { AntigravityRuntimeManager.installedRuntimeSync() },
            prepareSessionHome: {
                let sessionHome = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("RepoPrompt CE/Antigravity/Profiles/default", isDirectory: true)
                try FileManager.default.createDirectory(at: sessionHome, withIntermediateDirectories: true)
                return sessionHome
            },
            toolNames: ACPAppToolNameResolution.current,
            installedCLI: { AntigravityCLILocator.installedCommand() },
            operation: operation
        )
    }
}

extension AntigravityCLILocator {
    static func isRuntimeInstalled() -> Bool {
        isRuntimeInstalled(
            environment: ProcessInfo.processInfo.environment,
            legacyRuntimeCheck: { AntigravityRuntimeManager.installedRuntimeSync() != nil }
        )
    }
}

extension AntigravityAgentToolPreferences {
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

extension AntigravityACPHeadlessAgentProvider {
    convenience init(
        modelString: String?,
        workspace: AntigravityTemporaryWorkspace = AntigravityTemporaryWorkspace(),
        makeProvider: @escaping @Sendable () async throws -> AntigravityACPAgentProvider = {
            AntigravityACPAgentProvider(operation: .contextBuilder)
        }
    ) {
        self.init(
            modelString: modelString,
            workspace: workspace,
            hostFactory: { ACPAgentSessionAppHost(allowsModelCatalogPublication: false) },
            makeProvider: makeProvider
        )
    }
}

extension AntigravityChatProvider {
    convenience init() {
        self.init(
            hostFactory: { ACPAgentSessionAppHost(allowsModelCatalogPublication: false) },
            modelNameResolver: { $0.modelName },
            providerFactory: { AntigravityACPAgentProvider(operation: .chat) }
        )
    }
}
