import Foundation
import RepoPromptAIContracts

/// Source of effective provider permissions for Agent Mode runs.
///
/// User-configured runs read the existing provider preference wrappers or injected
/// `AgentPermissionSecureStore`. MCP-originated runs use the sub-agent permission
/// policy: Safe Managed by default, optional inherited provider settings, or one
/// concrete provider-native override without mutating direct-agent preferences.
package enum AgentProviderPermissionProfile: Equatable {
    case userConfigured
    case mcpSafeDefaults
    case providerOverride(AgentProviderPermissionLevelID)
}

package extension AgentProviderPermissionProfile {
    var codexSuppressesThirdPartyMCPServers: Bool {
        switch self {
        case .mcpSafeDefaults:
            true
        case .userConfigured, .providerOverride:
            false
        }
    }

    func codexPermissionLevel(
        loadUserConfigured: () -> CodexPermissionLevel
    ) -> CodexPermissionLevel {
        switch self {
        case .userConfigured: loadUserConfigured()
        case .mcpSafeDefaults: .autoReview
        case let .providerOverride(.codex(level)): level
        case .providerOverride: .defaultPermission
        }
    }

    func claudePermissionLevel(
        loadUserConfigured: () -> ClaudePermissionLevel
    ) -> ClaudePermissionLevel {
        switch self {
        case .userConfigured: loadUserConfigured()
        case .mcpSafeDefaults: .requireApproval
        case let .providerOverride(.claude(level)): level
        case .providerOverride: .requireApproval
        }
    }

    func openCodePermissionLevel(
        loadUserConfigured: () -> OpenCodePermissionLevel
    ) -> OpenCodePermissionLevel {
        switch self {
        case .userConfigured: loadUserConfigured()
        case .mcpSafeDefaults: .managedDefault
        case let .providerOverride(.openCode(level)): level
        case .providerOverride: .managedDefault
        }
    }

    func antigravityPermissionLevel(
        loadUserConfigured: () -> AntigravityPermissionLevel
    ) -> AntigravityPermissionLevel {
        switch self {
        case .userConfigured: loadUserConfigured()
        case .mcpSafeDefaults: .autoEdit
        case let .providerOverride(.antigravity(level)): level
        case .providerOverride: .autoEdit
        }
    }

    func cursorPermissionLevel(
        loadUserConfigured: () -> CursorPermissionLevel
    ) -> CursorPermissionLevel {
        switch self {
        case .userConfigured: loadUserConfigured()
        case .mcpSafeDefaults: .managedDefault
        case let .providerOverride(.cursor(level)): level
        case .providerOverride: .managedDefault
        }
    }

    func grokBuildPermissionLevel(
        loadUserConfigured: () -> GrokBuildPermissionLevel
    ) -> GrokBuildPermissionLevel {
        switch self {
        case .userConfigured: loadUserConfigured()
        case .mcpSafeDefaults: .managedDefault
        case let .providerOverride(.grokBuild(level)): level
        case .providerOverride: .managedDefault
        }
    }

    func piPermissionLevel(
        loadUserConfigured: () -> PiPermissionLevel
    ) -> PiPermissionLevel {
        switch self {
        case .userConfigured: loadUserConfigured()
        case .mcpSafeDefaults: .mcpOnly
        case let .providerOverride(.pi(level)): level
        case .providerOverride: .mcpOnly
        }
    }

    func devinPermissionLevel(
        userConfigured: DevinPermissionLevel
    ) -> DevinPermissionLevel {
        switch self {
        case .userConfigured: userConfigured
        case .mcpSafeDefaults: .normal
        case let .providerOverride(.devin(level)): level
        case .providerOverride: .normal
        }
    }

    func museCodePermissionLevel(
        loadUserConfigured: () -> MuseCodePermissionLevel
    ) -> MuseCodePermissionLevel {
        switch self {
        case .userConfigured: loadUserConfigured()
        case .mcpSafeDefaults: .onRequest
        case let .providerOverride(.museCode(level)): level
        case .providerOverride: .onRequest
        }
    }
}
