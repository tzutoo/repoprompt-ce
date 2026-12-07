import Foundation
import RepoPromptAIContracts
import RepoPromptSettingsCore

/// Cross-platform Antigravity permission preferences backed by `AgentPermissionSecureStore`
/// and `ProviderPreferenceBackingStore`, failing closed to `.autoEdit`.
package enum AntigravityAgentToolPreferences: Sendable {
    package typealias PermissionLevel = AntigravityPermissionLevel

    package static let permissionLevelKey = "antigravityACPAgentMode"

    package static func permissionLevel(
        store: (any ProviderPreferenceBackingStore)?,
        secureStore: AgentPermissionSecureStore? = nil
    ) -> PermissionLevel {
        if let secureStore {
            return secureStore.antigravityPermissions().permissionLevel()
        }
        return PermissionLevel.from(rawValue: store?.string(forKey: permissionLevelKey))
    }

    package static func setPermissionLevel(
        _ level: PermissionLevel,
        store: (any ProviderPreferenceBackingStore)?,
        secureStore: AgentPermissionSecureStore? = nil
    ) {
        if let secureStore {
            secureStore.setAntigravityPermissionLevel(level)
            return
        }
        store?.set(level.rawValue, forKey: permissionLevelKey)
    }
}
