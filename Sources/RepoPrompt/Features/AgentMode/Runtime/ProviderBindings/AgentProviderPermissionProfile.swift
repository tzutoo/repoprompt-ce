import Foundation
import RepoPromptAIContracts
import RepoPromptPiRuntime
import RepoPromptSettingsCore

/// Source of effective provider permissions for Agent Mode runs.
///
/// User-configured runs read the existing provider preference wrappers. MCP-originated
/// runs use the sub-agent permission policy: Safe Managed by default, optional inherited
/// provider settings, or one concrete provider-native override without mutating direct-agent
/// preferences.
enum AgentProviderPermissionProfile: Hashable {
    case userConfigured
    case mcpSafeDefaults
    case providerOverride(AgentProviderPermissionLevelID)
}

// MARK: - Compatibility helpers

extension AgentProviderPermissionProfile {
    var codexSandboxMode: CodexAgentToolPreferences.SandboxMode {
        switch self {
        case .userConfigured:
            CodexAgentToolPreferences.sandboxMode()
        case .mcpSafeDefaults:
            CodexAgentToolPreferences.PermissionLevel.autoReview.sandboxMode
        case let .providerOverride(.codex(level)):
            level.sandboxMode
        case .providerOverride:
            CodexAgentToolPreferences.PermissionLevel.defaultPermission.sandboxMode
        }
    }

    var codexApprovalPolicy: CodexAgentToolPreferences.ApprovalPolicy {
        switch self {
        case .userConfigured:
            CodexAgentToolPreferences.approvalPolicy()
        case .mcpSafeDefaults:
            CodexAgentToolPreferences.PermissionLevel.autoReview.approvalPolicy
        case let .providerOverride(.codex(level)):
            level.approvalPolicy
        case .providerOverride:
            CodexAgentToolPreferences.PermissionLevel.defaultPermission.approvalPolicy
        }
    }

    var codexApprovalReviewer: CodexAgentToolPreferences.ApprovalReviewer {
        switch self {
        case .userConfigured:
            CodexAgentToolPreferences.approvalReviewer()
        case .mcpSafeDefaults:
            CodexAgentToolPreferences.PermissionLevel.autoReview.approvalReviewer
        case let .providerOverride(.codex(level)):
            level.approvalReviewer
        case .providerOverride:
            CodexAgentToolPreferences.PermissionLevel.defaultPermission.approvalReviewer
        }
    }

    func codexBashToolEnabled(
        userConfigured: Bool = CodexAgentToolPreferences.bashToolEnabled()
    ) -> Bool {
        switch self {
        case .mcpSafeDefaults:
            true
        case .userConfigured, .providerOverride:
            userConfigured
        }
    }

    var codexSuppressesThirdPartyMCPServers: Bool {
        switch self {
        case .mcpSafeDefaults:
            true
        case .userConfigured, .providerOverride:
            false
        }
    }

    func codexPermissionLevel(
        userConfigured: CodexAgentToolPreferences.PermissionLevel = CodexAgentToolPreferences.permissionLevel()
    ) -> CodexAgentToolPreferences.PermissionLevel {
        codexPermissionLevel(loadUserConfigured: { userConfigured })
    }

    var claudePermissionMode: String {
        switch self {
        case .userConfigured:
            ClaudeAgentToolPreferences.permissionMode()
        case .mcpSafeDefaults:
            ClaudeAgentToolPreferences.PermissionLevel.requireApproval.permissionMode
        case let .providerOverride(.claude(level)):
            level.permissionMode
        case .providerOverride:
            ClaudeAgentToolPreferences.PermissionLevel.requireApproval.permissionMode
        }
    }

    /// Effective pi permission raw for native launch. Recycled through the shared
    /// Claude coordinator `permissionMode` field so a chat-dropdown change can
    /// recycle the pi process on the next idle turn.
    var piPermissionMode: String {
        piPermissionLevel().rawValue
    }

    func claudePermissionLevel(
        userConfigured: ClaudeAgentToolPreferences.PermissionLevel = ClaudeAgentToolPreferences.permissionLevel()
    ) -> ClaudeAgentToolPreferences.PermissionLevel {
        claudePermissionLevel(loadUserConfigured: { userConfigured })
    }

    var openCodeSessionModeID: String {
        switch self {
        case .userConfigured:
            OpenCodeAgentToolPreferences.sessionModeID()
        case .mcpSafeDefaults:
            OpenCodeAgentToolPreferences.PermissionLevel.managedDefault.sessionModeID
        case let .providerOverride(.openCode(level)):
            level.sessionModeID
        case .providerOverride:
            OpenCodeAgentToolPreferences.PermissionLevel.managedDefault.sessionModeID
        }
    }

    func openCodePermissionLevel(
        userConfigured: OpenCodeAgentToolPreferences.PermissionLevel = OpenCodeAgentToolPreferences.permissionLevel()
    ) -> OpenCodeAgentToolPreferences.PermissionLevel {
        openCodePermissionLevel(loadUserConfigured: { userConfigured })
    }

    func cursorPermissionLevel(
        userConfigured: CursorAgentToolPreferences.PermissionLevel = CursorAgentToolPreferences.permissionLevel()
    ) -> CursorAgentToolPreferences.PermissionLevel {
        cursorPermissionLevel(loadUserConfigured: { userConfigured })
    }

    func grokBuildPermissionLevel(
        userConfigured: GrokBuildAgentToolPreferences.PermissionLevel = GrokBuildAgentToolPreferences.permissionLevel()
    ) -> GrokBuildAgentToolPreferences.PermissionLevel {
        grokBuildPermissionLevel(loadUserConfigured: { userConfigured })
    }

    func codexPermissionLevel(loadUserConfigured: () -> CodexAgentToolPreferences.PermissionLevel) -> CodexAgentToolPreferences.PermissionLevel {
        switch self {
        case .userConfigured: loadUserConfigured()
        case .mcpSafeDefaults: .autoReview
        case let .providerOverride(.codex(level)): level
        case .providerOverride: .defaultPermission
        }
    }

    func claudePermissionLevel(loadUserConfigured: () -> ClaudeAgentToolPreferences.PermissionLevel) -> ClaudeAgentToolPreferences.PermissionLevel {
        switch self {
        case .userConfigured: loadUserConfigured()
        case .mcpSafeDefaults: .requireApproval
        case let .providerOverride(.claude(level)): level
        case .providerOverride: .requireApproval
        }
    }

    func openCodePermissionLevel(loadUserConfigured: () -> OpenCodeAgentToolPreferences.PermissionLevel) -> OpenCodeAgentToolPreferences.PermissionLevel {
        switch self {
        case .userConfigured: loadUserConfigured()
        case .mcpSafeDefaults: .managedDefault
        case let .providerOverride(.openCode(level)): level
        case .providerOverride: .managedDefault
        }
    }

    func antigravityPermissionLevel(loadUserConfigured: () -> AntigravityAgentToolPreferences.PermissionLevel) -> AntigravityAgentToolPreferences.PermissionLevel {
        switch self {
        case .userConfigured: loadUserConfigured()
        case .mcpSafeDefaults: .autoEdit
        case let .providerOverride(.antigravity(level)): level
        case .providerOverride: .autoEdit
        }
    }

    func cursorPermissionLevel(loadUserConfigured: () -> CursorAgentToolPreferences.PermissionLevel) -> CursorAgentToolPreferences.PermissionLevel {
        switch self {
        case .userConfigured: loadUserConfigured()
        case .mcpSafeDefaults: .managedDefault
        case let .providerOverride(.cursor(level)): level
        case .providerOverride: .managedDefault
        }
    }

    func grokBuildPermissionLevel(loadUserConfigured: () -> GrokBuildAgentToolPreferences.PermissionLevel) -> GrokBuildAgentToolPreferences.PermissionLevel {
        switch self {
        case .userConfigured: loadUserConfigured()
        case .mcpSafeDefaults: .managedDefault
        case let .providerOverride(.grokBuild(level)): level
        case .providerOverride: .managedDefault
        }
    }

    func piPermissionLevel(
        userConfigured: PiAgentToolPreferences.PermissionLevel = PiAgentToolPreferences.permissionLevel()
    ) -> PiAgentToolPreferences.PermissionLevel {
        switch self {
        case .userConfigured: userConfigured
        case .mcpSafeDefaults: .mcpOnly
        case let .providerOverride(.pi(level)): level
        case .providerOverride: .mcpOnly
        }
    }

    func devinPermissionLevel(
        userConfigured: DevinAgentToolPreferences.PermissionLevel
    ) -> DevinAgentToolPreferences.PermissionLevel {
        switch self {
        case .userConfigured: userConfigured
        case .mcpSafeDefaults: .normal
        case let .providerOverride(.devin(level)): level
        case .providerOverride: .normal
        }
    }

    func museCodePermissionLevel(
        userConfigured: MuseCodeAgentToolPreferences.PermissionLevel = MuseCodeAgentToolPreferences.permissionLevel()
    ) -> MuseCodeAgentToolPreferences.PermissionLevel {
        museCodePermissionLevel(loadUserConfigured: { userConfigured })
    }

    func museCodePermissionLevel(loadUserConfigured: () -> MuseCodeAgentToolPreferences.PermissionLevel) -> MuseCodeAgentToolPreferences.PermissionLevel {
        switch self {
        case .userConfigured: loadUserConfigured()
        case .mcpSafeDefaults: .onRequest
        case let .providerOverride(.museCode(level)): level
        case .providerOverride: .onRequest
        }
    }

    var museCodeSessionModeID: String {
        museCodePermissionLevel().sessionModeID
    }

    func acpSessionModeID(for agent: AgentProviderKind) -> String? {
        switch agent {
        case .openCode:
            openCodeSessionModeID
        case .museCode:
            museCodeSessionModeID
        case .cursor, .grokBuild, .antigravity, .devin:
            nil
        case .piAgent:
            nil
        case .claudeCode, .claudeCodeGLM, .kimiCode, .customClaudeCompatible, .codexExec:
            nil
        }
    }
}
