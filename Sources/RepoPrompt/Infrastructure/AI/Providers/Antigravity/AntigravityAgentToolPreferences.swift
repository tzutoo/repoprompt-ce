import Foundation
import RepoPromptAIContracts
import RepoPromptSettingsCore

enum AntigravityAgentToolPreferences {
    typealias PermissionLevel = AntigravityPermissionLevel

    private static let key = "antigravityACPAgentMode"

    static func permissionLevel(
        defaults: UserDefaults = .standard,
        secureStore: AgentPermissionSecureStore? = nil
    ) -> PermissionLevel {
        if let secureStore = resolvedSecureStore(defaults: defaults, secureStore: secureStore) {
            return secureStore.antigravityPermissions().permissionLevel()
        }
        return PermissionLevel.from(rawValue: defaults.string(forKey: key))
    }

    static func setPermissionLevel(
        _ level: PermissionLevel,
        defaults: UserDefaults = .standard,
        secureStore: AgentPermissionSecureStore? = nil
    ) {
        if let secureStore = resolvedSecureStore(defaults: defaults, secureStore: secureStore) {
            secureStore.setAntigravityPermissionLevel(level)
            return
        }
        defaults.set(level.rawValue, forKey: key)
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
