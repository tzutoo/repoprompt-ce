import Foundation
import RepoPromptAgentProviderContracts
import RepoPromptAIContracts
import RepoPromptSettingsCore

/// Persisted Codex tool preference snapshot for editing/display.
///
/// Permission profiles are applied through `AgentProviderRuntimePermissionBinding`; these
/// values intentionally mirror existing UserDefaults-backed tool preferences even when a
/// caller is rendering an externally managed or MCP-safe permission profile.
struct CodexToolSettingsBinding: Equatable {
    let bashToolEnabled: Bool
    let searchToolEnabled: Bool
    let goalSupportEnabled: Bool
    let computerUseEnabled: Bool
    /// Controls Codex Agent Mode app-server reasoning summary config only; this is not a
    /// general model reasoning-effort preference.
    let reasoningSummariesEnabled: Bool
    /// Controls Codex local memory generation and reuse across app-server threads.
    let memoriesEnabled: Bool
    let appsEnabled: Bool
    let pluginsEnabled: Bool
    let mcpElicitationEnabled: Bool
    let toolSuggestionsEnabled: Bool
    let mcpServerEntries: [MCPIntegrationHelper.CodexServerEntry]
    /// Keys are lowercased/trimmed toggle keys derived from each entry's normalized name,
    /// matching the current AgentInputBar lookup convention.
    let mcpServerStatesByNormalizedName: [String: Bool]
}

/// Persisted Claude tool preference snapshot for editing/display.
///
/// Permission profiles are applied through `AgentProviderRuntimePermissionBinding`; these
/// values intentionally mirror existing UserDefaults-backed tool preferences even when a
/// caller is rendering an externally managed or MCP-safe permission profile. `effortLevel`
/// is resolved for the selected model when a model context is available.
struct ClaudeToolSettingsBinding: Equatable {
    let bashToolEnabled: Bool
    let mcpStrictModeEnabled: Bool
    let toolSearchEnabled: Bool
    let effortLevel: ClaudeCodeEffortLevel
    let agentModePromptDelivery: ClaudeAgentToolPreferences.AgentModePromptDelivery
}

/// Complete provider controls snapshot for the selected agent/provider.
///
/// `runtimePermission` is the profile-aware launch/runtime contract. Provider-specific
/// tool snapshots are Settings/editing snapshots for direct provider controls; callers
/// that are only previewing sub-agent policy should prefer capability summaries unless
/// they explicitly need a runtime binding.
struct AgentProviderControlsBinding: Equatable {
    let revision: Int
    let selectedAgent: AgentProviderKind
    let providerID: AgentProviderBindingID
    let permission: AgentPermissionChromeBinding
    let runtimePermission: AgentProviderRuntimePermissionBinding
    let codexTools: CodexToolSettingsBinding?
    let claudeTools: ClaudeToolSettingsBinding?
}
