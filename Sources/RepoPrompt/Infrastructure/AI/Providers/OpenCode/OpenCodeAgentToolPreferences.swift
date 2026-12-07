import Foundation
import RepoPromptACPProviders
import RepoPromptAIContracts
import RepoPromptSettingsCore

enum OpenCodeAgentToolPreferences {
    typealias PermissionLevel = OpenCodePermissionLevel

    private static let sessionModeKey = "openCodeACPSessionMode"

    static func sessionModeID(
        defaults: UserDefaults = .standard,
        secureStore: AgentPermissionSecureStore? = nil
    ) -> String {
        if let secureStore = resolvedSecureStore(defaults: defaults, secureStore: secureStore) {
            return secureStore.openCodePermissions().sessionModeID()
        }
        let raw = defaults.string(forKey: sessionModeKey)
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed, !trimmed.isEmpty {
            return PermissionLevel.from(sessionModeID: trimmed).sessionModeID
        }
        return PermissionLevel.managedDefault.sessionModeID
    }

    static func setSessionModeID(
        _ mode: String,
        defaults: UserDefaults = .standard,
        secureStore: AgentPermissionSecureStore? = nil
    ) {
        let trimmed = mode.trimmingCharacters(in: .whitespacesAndNewlines)
        let level = trimmed.isEmpty ? PermissionLevel.managedDefault : PermissionLevel.from(sessionModeID: trimmed)
        if let secureStore = resolvedSecureStore(defaults: defaults, secureStore: secureStore) {
            secureStore.updateOpenCodePermissions { document in
                document.permissionLevelRaw = level.rawValue
            }
            return
        }
        defaults.set(level.sessionModeID, forKey: sessionModeKey)
    }

    static func permissionLevel(
        defaults: UserDefaults = .standard,
        secureStore: AgentPermissionSecureStore? = nil
    ) -> PermissionLevel {
        if let secureStore = resolvedSecureStore(defaults: defaults, secureStore: secureStore) {
            return secureStore.openCodePermissions().permissionLevel()
        }
        return PermissionLevel.from(sessionModeID: sessionModeID(defaults: defaults))
    }

    static func setPermissionLevel(
        _ level: PermissionLevel,
        defaults: UserDefaults = .standard,
        secureStore: AgentPermissionSecureStore? = nil
    ) {
        if let secureStore = resolvedSecureStore(defaults: defaults, secureStore: secureStore) {
            secureStore.setOpenCodePermissionLevel(level)
            return
        }
        setSessionModeID(level.sessionModeID, defaults: defaults)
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
