import Foundation
import RepoPromptAgentProviderContracts
import RepoPromptDomainRuntime
import RepoPromptPiProvider
import RepoPromptShared

/// Single core import point for the `RepoPromptPiProvider` package, mirroring
/// `ClaudeCompatibleProviderRuntimeBridge`. Files outside this bridge must not
/// `import RepoPromptPiProvider`; they reference the aliases declared here.
///
/// The package owns the pi RPC codec, model-catalog DTOs, launch arguments, and
/// the ephemeral built-in MCP injector (`pi.registerMcpServer`). Core owns
/// process control, persistence, and Agent Mode wiring.
package enum PiProviderRuntimeBridge {
    // MARK: - Type aliases (package DTO surface used by core)

    package typealias JSONValue = PiJSONValue
    package typealias RPCCommand = PiRPCCommand
    package typealias RPCEvent = PiRPCEvent
    package typealias RPCResponse = PiRPCResponse
    package typealias RPCWire = PiRPCWire
    package typealias RPCLineAccumulator = PiRPCLineAccumulator
    package typealias ImageAttachment = PiImageAttachment
    package typealias StreamingBehavior = PiStreamingBehavior
    package typealias QueueDeliveryMode = PiQueueDeliveryMode

    package typealias LaunchMode = PiLaunchMode
    package typealias LaunchOptions = PiLaunchOptions
    package typealias ModelSelection = PiModelSelection
    package typealias SessionSelection = PiSessionSelection
    package typealias ToolProfile = PiToolProfile
    package typealias ExtensionPolicy = PiExtensionPolicy
    package typealias UserGlobalExtensionDiscovery = PiUserGlobalExtensionDiscovery

    package typealias ModelDescriptor = PiModelDescriptor
    package typealias ThinkingLevel = PiThinkingLevel
    package typealias ThinkingLevelMapping = PiThinkingLevelMapping
    package typealias SessionState = PiSessionState
    package typealias SessionStats = PiSessionStats
    package typealias SessionEntryList = PiSessionEntryList
    package typealias DiscoveredCommand = PiDiscoveredCommand

    package typealias MCPServerConfiguration = PiBuiltinMCPServerConfiguration
    package typealias MCPExposure = PiBuiltinMCPExposure
    package typealias MCPClientIdentity = PiBuiltinMCPClientIdentity
    package typealias MCPInjector = PiBuiltinMCPInjector
    package typealias ApprovalGate = PiApprovalGate
    package typealias ExtensionUIRequest = PiExtensionUIRequest
    package typealias AssistantMessageDelta = PiAssistantMessageDelta
    package typealias AgentMessage = PiAgentMessage
    package typealias TokenUsage = PiTokenUsage

    // MARK: - Pure helpers

    /// MCP initialize name presented by pi's built-in client.
    package static let mcpClientName = PiBuiltinMCPClientIdentity.clientName

    /// Maps a Claude-shaped native effort onto pi's thinking-level vocabulary.
    /// `off` / `minimal` are Pi-only and applied through `applyThinkingLevel`.
    package static func thinkingLevel(for effort: NativeAgentRuntimeEffortLevel) -> String {
        effort.rawValue
    }

    /// `--no-extensions -e builtin:mcp`, user-global `~/.pi/agent/extensions`, and an
    /// optional injector that registers the RepoPrompt server for this process only.
    package static func managedExtensionPolicy(injectorPath: String? = nil, gatePath: String? = nil) -> ExtensionPolicy {
        .builtinMCPWithDiscoveredUserGlobalExtensions(injectorPath: injectorPath, gatePath: gatePath)
    }

    /// Built-in MCP registration for the RepoPrompt CE server. `direct` exposure
    /// makes the first prompt wait for the connection; timeout covers subagent waits.
    package static func managedRepoPromptMCPServerConfiguration(
        _ server: RepoPromptMCPServerConfiguration
    ) -> MCPServerConfiguration {
        MCPServerConfiguration(
            command: server.command,
            arguments: server.args,
            environment: server.environmentDictionary,
            timeoutSeconds: MCPTimeoutPolicy.piBuiltinMCPRequestTimeoutSeconds,
            exposure: .direct,
            description: "RepoPrompt CE tools"
        )
    }
}
