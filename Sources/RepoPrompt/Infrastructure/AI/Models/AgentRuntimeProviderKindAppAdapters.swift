import Foundation
import RepoPromptAIContracts
import RepoPromptDomainRuntime
import RepoPromptSettingsCore

extension ClaudeCodeRuntimeVariant {
    var compatibleBackendID: ClaudeCodeCompatibleBackendID? {
        switch self {
        case .standard:
            nil
        case .glm:
            .glmZAI
        case .kimi:
            .kimi
        case .customCompatible:
            .custom
        }
    }
}

extension AgentProviderKind {
    /// Grok Build presents `grok-shell-<injected server name>` (here `grok-shell-RepoPromptCEGrokRuntime`)
    /// to MCP servers. The hint must equal that exact registered name: the pending run-scoped
    /// tab-context store keys are raw client names (no family canonicalization), so a
    /// family-only hint would never bind the run's frozen tab context. The canonical
    /// `grok-shell` family in `MCPClientIdentity` still covers family-level matching.
    static let grokBuildMCPClientID = "grok-shell-\(RepoPromptMCPServerConfiguration.grokBuildRuntimeServerName)"
    /// pi's built-in MCP client presents `pi` to MCP servers (`new McpClient({ name: "pi" })`).
    /// Run-scoped tab-context store keys are raw client names, so the hint must equal that
    /// exact registered name.
    static let piMCPClientID = "pi"

    var displayName: String {
        switch self {
        case .claudeCode:
            "Claude Code"
        case .codexExec:
            "Codex CLI"
        case .openCode:
            "OpenCode"
        case .cursor:
            "Cursor CLI"
        case .grokBuild:
            "Grok Build"
        case .piAgent:
            "pi"
        case .antigravity:
            "Google Antigravity"
        case .devin:
            "Devin CLI"
        case .museCode:
            "Muse Code"
        case .claudeCodeGLM:
            ClaudeCodeCompatibleBackendStore.shared.config(for: .glmZAI).normalizedDisplayName
        case .kimiCode:
            ClaudeCodeCompatibleBackendStore.shared.config(for: .kimi).normalizedDisplayName
        case .customClaudeCompatible:
            ClaudeCodeCompatibleBackendStore.shared.config(for: .custom).normalizedDisplayName
        }
    }

    var mcpClientNameHint: String? {
        switch self {
        case .claudeCode, .claudeCodeGLM, .kimiCode, .customClaudeCompatible:
            Self.claudeMCPClientID
        case .codexExec:
            Self.codexMCPClientID
        case .openCode:
            Self.openCodeMCPClientID
        case .cursor:
            Self.cursorMCPClientID
        case .grokBuild:
            Self.grokBuildMCPClientID
        case .piAgent:
            Self.piMCPClientID
        case .antigravity:
            "antigravity-client"
        case .devin:
            Self.devinMCPClientID
        case .museCode:
            // Muse's ACP agentInfo name is "muse"; it does not currently connect
            // editor-supplied MCP servers, so this is a forward-looking hint only.
            "muse"
        }
    }

    /// Human-readable description for MCP discovery (list_agents).
    var agentDescription: String {
        switch self {
        case .claudeCode:
            return "Anthropic's Claude Code agent. Strong at general-purpose development, code understanding, architecture, and open-ended reasoning tasks."
        case .codexExec:
            return "OpenAI's Codex CLI agent. Optimized for tool-driven engineering workflows. Supports configurable reasoning effort levels per model."
        case .antigravity:
            return "Google Antigravity ACP agent. Supports Agent Mode and delegated sessions through the Antigravity CLI."
        case .openCode:
            return "OpenCode ACP agent. Interactive Agent Mode uses RepoPrompt MCP tools; headless discovery/delegate runs use RepoPrompt's managed no-native-tools mode."
        case .cursor:
            return "Cursor CLI ACP agent. Uses Cursor's ACP runtime and injects RepoPrompt MCP tools through ACP session configuration."
        case .grokBuild:
            return "xAI Grok Build ACP agent. Uses Grok Build's ACP runtime (`grok agent stdio`) and injects RepoPrompt MCP tools through ACP session configuration."
        case .piAgent:
            return "The pi coding agent (pi.dev) through its RPC mode with deterministic managed launches. RepoPrompt tools are injected via pi's built-in MCP (`pi.registerMcpServer`)."
        case .devin:
            return "Installed Devin ACP agent for Agent Mode, Context Builder, and delegated runs. RepoPrompt injects its MCP tools through an isolated configuration overlay."
        case .museCode:
            return "Meta Muse Code ACP agent. Runs through `muse acp` with Muse's native tools in Agent Mode, Context Builder, and delegated runs. RepoPrompt MCP tools are not injected into Muse sessions."
        case .claudeCodeGLM:
            let config = ClaudeCodeCompatibleBackendStore.shared.config(for: .glmZAI)
            if case let .claudeSlotMapping(mapping) = config.modelBehavior {
                let normalized = mapping.normalized
                return "Claude Code routed through the GLM integration. Slots: Haiku → \(normalized.haiku), Sonnet → \(normalized.sonnet), Opus → \(normalized.opus)."
            }
            return "Claude Code routed through the GLM integration for teams using that provider configuration."
        case .kimiCode:
            return "Claude Code routed through Kimi's Claude-compatible coding backend. Uses Kimi's no-model launch behavior."
        case .customClaudeCompatible:
            let config = ClaudeCodeCompatibleBackendStore.shared.config(for: .custom)
            switch config.modelBehavior {
            case .noModel:
                return "Claude Code routed through a custom Claude-compatible backend using no model flag."
            case let .claudeSlotMapping(mapping):
                let normalized = mapping.normalized
                return "Claude Code routed through a custom Claude-compatible backend. Slots: Haiku → \(normalized.haiku), Sonnet → \(normalized.sonnet), Opus → \(normalized.opus)."
            }
        }
    }
}
