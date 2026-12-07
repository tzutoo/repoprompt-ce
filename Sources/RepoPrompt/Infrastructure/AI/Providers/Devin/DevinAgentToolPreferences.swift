import Foundation
import RepoPromptAIContracts
import RepoPromptSettingsCore

enum DevinAgentToolPreferences {
    /// Top-level `devin --permission-mode` option, verified against devin 3000.10.21:
    /// "auto" auto-approves read-only tools, "accept-edits" also auto-approves workspace
    /// edits, "smart" additionally auto-runs actions a fast model judges safe, and
    /// "dangerous" auto-approves all tools. `autonomous` is intentionally excluded: it
    /// requires `--sandbox`, which this integration does not launch with.
    static let permissionModeArgumentName = DevinPermissionLevel.permissionModeArgumentName

    /// Picker order is `allCases` order.
    typealias PermissionLevel = DevinPermissionLevel

    private static let permissionLevelKey = "devinPermissionLevel"

    static func permissionLevel(
        defaults: UserDefaults = .standard,
        secureStore: AgentPermissionSecureStore? = nil
    ) -> PermissionLevel {
        if let secureStore = resolvedSecureStore(defaults: defaults, secureStore: secureStore) {
            let document = secureStore.devinPermissions()
            if secureStore.diagnostic(for: .devin) != nil {
                return .normal
            }
            return document.permissionLevel()
        }
        return PermissionLevel.from(rawValue: defaults.string(forKey: permissionLevelKey))
    }

    static func setPermissionLevel(
        _ level: PermissionLevel,
        defaults: UserDefaults = .standard,
        secureStore: AgentPermissionSecureStore? = nil
    ) {
        if let secureStore = resolvedSecureStore(defaults: defaults, secureStore: secureStore) {
            secureStore.setDevinPermissionLevel(level)
            return
        }
        defaults.set(level.rawValue, forKey: permissionLevelKey)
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
