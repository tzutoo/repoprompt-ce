import Foundation
import RepoPromptAIContracts
import RepoPromptSettingsCore

enum MuseCodeAgentToolPreferences {
    /// Canonical level type lives in RepoPromptAIContracts (`MuseCodePermissionLevel`)
    /// so SettingsCore-native binding/secure-store code can reference it without an
    /// app-layer dependency; this alias keeps app call sites unchanged.
    typealias PermissionLevel = MuseCodePermissionLevel

    private static let key = "museCodeACPAgentMode"

    static func permissionLevel(
        defaults: UserDefaults = .standard,
        secureStore: AgentPermissionSecureStore? = nil
    ) -> PermissionLevel {
        if let secureStore = resolvedSecureStore(defaults: defaults, secureStore: secureStore) {
            return secureStore.museCodePermissions().permissionLevel()
        }
        return PermissionLevel.from(rawValue: defaults.string(forKey: key))
    }

    static func setPermissionLevel(
        _ level: PermissionLevel,
        defaults: UserDefaults = .standard,
        secureStore: AgentPermissionSecureStore? = nil
    ) {
        if let secureStore = resolvedSecureStore(defaults: defaults, secureStore: secureStore) {
            secureStore.setMuseCodePermissionLevel(level)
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
