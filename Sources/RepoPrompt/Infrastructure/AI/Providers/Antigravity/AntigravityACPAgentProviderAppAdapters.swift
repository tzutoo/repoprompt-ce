import Foundation
import RepoPromptACPProviders
import RepoPromptAgentProviderContracts
import RepoPromptAIContracts
import RepoPromptDomainRuntime
import RepoPromptProcess
import RepoPromptSettingsCore

typealias AntigravityCLILocator = RepoPromptACPProviders.AntigravityCLILocator
typealias AntigravityIsolatedProfile = RepoPromptACPProviders.AntigravityIsolatedProfile
typealias AntigravityAgentToolPreferences = RepoPromptACPProviders.AntigravityAgentToolPreferences
typealias AntigravityACPControllerModelDiscoveryClient = RepoPromptACPProviders.AntigravityACPControllerModelDiscoveryClient
typealias AntigravityACPHeadlessAgentProvider = RepoPromptACPProviders.AntigravityACPHeadlessAgentProvider
typealias AntigravityChatProvider = RepoPromptACPProviders.AntigravityChatProvider

extension AntigravityACPAgentProvider {
    init(
        executablePath: String = "agy_acp_server.par",
        harnessPath: String? = nil,
        includeRepoPromptMCPServer: Bool = true,
        isolatedProfile: URL? = nil,
        customAgentName: String? = nil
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
            includeRepoPromptMCPServer: includeRepoPromptMCPServer,
            isolatedProfile: isolatedProfile,
            customAgentName: customAgentName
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
    convenience init(modelString: String?) {
        self.init(
            modelString: modelString,
            hostFactory: { ACPAgentSessionAppHost(allowsModelCatalogPublication: false) },
            providerFactory: { profile in
                AntigravityACPAgentProvider(
                    includeRepoPromptMCPServer: true,
                    isolatedProfile: profile.url,
                    customAgentName: profile.agentName
                )
            }
        )
    }
}

extension AntigravityChatProvider {
    convenience init() {
        self.init(
            hostFactory: { ACPAgentSessionAppHost(allowsModelCatalogPublication: false) },
            modelNameResolver: { $0.modelName },
            providerFactory: { profile in
                AntigravityACPAgentProvider(
                    includeRepoPromptMCPServer: false,
                    isolatedProfile: profile.url,
                    customAgentName: profile.agentName
                )
            }
        )
    }
}
