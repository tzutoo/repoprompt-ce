import Foundation
import RepoPromptAIContracts
import RepoPromptPiRuntime
import RepoPromptSettingsCore

// MARK: - App-defaulted compatibility helpers for AgentProviderPermissionProfile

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

    func piPermissionLevel(
        userConfigured: PiAgentToolPreferences.PermissionLevel = PiAgentToolPreferences.permissionLevel()
    ) -> PiAgentToolPreferences.PermissionLevel {
        piPermissionLevel(loadUserConfigured: { userConfigured })
    }

    func acpSessionModeID(for agent: AgentProviderKind) -> String? {
        switch agent {
        case .openCode:
            openCodeSessionModeID
        case .cursor, .grokBuild, .antigravity, .devin:
            nil
        case .piAgent:
            nil
        case .claudeCode, .claudeCodeGLM, .kimiCode, .customClaudeCompatible, .codexExec:
            nil
        }
    }
}
