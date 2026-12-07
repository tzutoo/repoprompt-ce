import Foundation
import RepoPromptAIContracts
import RepoPromptSettingsCore

package extension PiPermissionLevel {
    var launchToolProfile: PiProviderRuntimeBridge.ToolProfile {
        switch self {
        case .mcpOnly:
            .mcpOnly
        case .readOnly:
            .readOnly
        case .fullAccess:
            .standard
        }
    }
}

package enum PiAgentToolPreferences {
    package typealias PermissionLevel = PiPermissionLevel

    package static let permissionLevelKey = "PiAgentPermissionLevel"
    package static let lastUsedThinkingLevelKey = "piAgent.thinking.lastUsedLevel"
    package static let lastUsedThinkingLevelByModelSlugKey = "piAgent.thinking.lastUsedLevelByModelSlug"

    package static func permissionLevel(
        store: (any ProviderPreferenceBackingStore)?,
        secureStore: AgentPermissionSecureStore? = nil
    ) -> PermissionLevel {
        if let secureStore {
            let stored = secureStore.piPermissions().permissionLevel()
            if let legacyRaw = store?.string(forKey: permissionLevelKey),
               let legacy = PermissionLevel(rawValue: legacyRaw),
               stored == .mcpOnly,
               legacy != .mcpOnly
            {
                secureStore.setPiPermissionLevel(legacy)
                return legacy
            }
            return stored
        }
        return PermissionLevel(rawValue: store?.string(forKey: permissionLevelKey) ?? "") ?? .mcpOnly
    }

    package static func setPermissionLevel(
        _ level: PermissionLevel,
        store: (any ProviderPreferenceBackingStore)?,
        secureStore: AgentPermissionSecureStore? = nil
    ) {
        if let secureStore {
            secureStore.setPiPermissionLevel(level)
            return
        }
        store?.set(level.rawValue, forKey: permissionLevelKey)
    }

    package static func lastUsedThinkingEffort(
        store: any ProviderPreferenceBackingStore
    ) -> CodexReasoningEffort? {
        CodexReasoningEffort.parse(store.string(forKey: lastUsedThinkingLevelKey))
    }

    package static func lastUsedThinkingEffort(
        forModelRaw modelRaw: String?,
        store: any ProviderPreferenceBackingStore
    ) -> CodexReasoningEffort? {
        let slug = AgentModelDefaults.reasoningEffortPreferenceSlug(forModelRaw: modelRaw)
        if let rawValue = rawLastUsedThinkingEffortsByModelSlug(store: store)[slug],
           let effort = CodexReasoningEffort.parse(rawValue)
        {
            return effort
        }
        return lastUsedThinkingEffort(store: store)
    }

    package static func setLastUsedThinkingEffort(
        _ effort: CodexReasoningEffort?,
        forModelRaw modelRaw: String? = nil,
        store: any ProviderPreferenceBackingStore
    ) {
        let slug = AgentModelDefaults.reasoningEffortPreferenceSlug(forModelRaw: modelRaw)
        var stored = rawLastUsedThinkingEffortsByModelSlug(store: store)
        guard let effort else {
            stored.removeValue(forKey: slug)
            store.set(stored, forKey: lastUsedThinkingLevelByModelSlugKey)
            store.set(nil as String?, forKey: lastUsedThinkingLevelKey)
            return
        }
        stored[slug] = effort.rawValue
        store.set(stored, forKey: lastUsedThinkingLevelByModelSlugKey)
        store.set(effort.rawValue, forKey: lastUsedThinkingLevelKey)
    }

    private static func rawLastUsedThinkingEffortsByModelSlug(
        store: any ProviderPreferenceBackingStore
    ) -> [String: String] {
        store.stringDictionary(forKey: lastUsedThinkingLevelByModelSlugKey) ?? [:]
    }
}
