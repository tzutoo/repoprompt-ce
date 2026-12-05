import Foundation
import RepoPromptACPProviders
import RepoPromptClaudeProvider
import RepoPromptCodexProvider
import RepoPromptHTTPProviders
import RepoPromptPlatform
import RepoPromptProcess
import RepoPromptSecureStorage

/// Multi-provider readiness catalog exposed by `RepoPromptDaemonHost`.
///
/// Aggregates all headless-capable first-party providers (Codex, Claude, ACP/OpenCode/Devin/
/// Grok/Cursor, and HTTP OpenAI/Anthropic/OpenRouter/Azure/Custom) so resident daemon and
/// desktop clients observe one consistent provider surface across macOS, Linux, and Windows.
public struct DaemonProviderCatalog: Sendable {
    public init() {}

    public func currentSnapshot(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [DaemonProviderDescriptor] {
        let searchPaths = PlatformEnvironment.splitPathVariable(environment["PATH"] ?? "")
        let hasClaudeCLI = Self.binaryExists("claude", in: searchPaths)
        let hasCodexCLI = Self.binaryExists("codex", in: searchPaths)
        let hasOpenCodeCLI = Self.binaryExists("opencode", in: searchPaths)
        let hasDevinCLI = Self.binaryExists("devin", in: searchPaths)
        let hasGrokCLI = Self.binaryExists("grok", in: searchPaths)

        let hasOpenAIKey = Self.hasEnvOrStoredCredential(
            envKey: "OPENAI_API_KEY",
            account: .openAIAPI,
            environment: environment
        )
        let hasAnthropicKey = Self.hasEnvOrStoredCredential(
            envKey: "ANTHROPIC_API_KEY",
            account: .anthropicAPI,
            environment: environment
        )
        let hasOpenRouterKey = Self.hasEnvOrStoredCredential(
            envKey: "OPENROUTER_API_KEY",
            account: .openRouterAPI,
            environment: environment
        )

        return [
            DaemonProviderDescriptor(
                id: "codex",
                displayName: "Codex",
                kind: "cli",
                available: hasCodexCLI
            ),
            DaemonProviderDescriptor(
                id: "claude",
                displayName: "Claude Code",
                kind: "cli",
                available: hasClaudeCLI
            ),
            DaemonProviderDescriptor(
                id: "opencode",
                displayName: "OpenCode (ACP)",
                kind: "acp",
                available: hasOpenCodeCLI
            ),
            DaemonProviderDescriptor(
                id: "devin",
                displayName: "Devin (ACP)",
                kind: "acp",
                available: hasDevinCLI
            ),
            DaemonProviderDescriptor(
                id: "grok-build",
                displayName: "Grok Build (ACP)",
                kind: "acp",
                available: hasGrokCLI
            ),
            DaemonProviderDescriptor(
                id: "openai",
                displayName: "OpenAI",
                kind: "http",
                available: hasOpenAIKey
            ),
            DaemonProviderDescriptor(
                id: "anthropic",
                displayName: "Anthropic",
                kind: "http",
                available: hasAnthropicKey
            ),
            DaemonProviderDescriptor(
                id: "openrouter",
                displayName: "OpenRouter",
                kind: "http",
                available: hasOpenRouterKey
            )
        ]
    }

    private static func hasEnvOrStoredCredential(
        envKey: String,
        account: SecureStorageAccount,
        environment: [String: String]
    ) -> Bool {
        if let raw = environment[envKey]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty
        {
            return true
        }
        let service = SecureKeysService()
        if let value = try? service.getPlainValue(for: account, accessMode: .nonInteractive(reason: .backgroundAvailabilityCheck)),
           !value.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines).isEmpty
        {
            return true
        }
        return false
    }

    private static func binaryExists(_ name: String, in directories: [String]) -> Bool {
        let fm = FileManager.default
        #if os(Windows)
            let candidates = [name, "\(name).exe", "\(name).cmd", "\(name).bat"]
        #else
            let candidates = [name]
        #endif
        for dir in directories where !dir.isEmpty {
            let dirURL = URL(fileURLWithPath: dir, isDirectory: true)
            for candidate in candidates {
                let path = dirURL.appendingPathComponent(candidate, isDirectory: false).path
                if fm.isExecutableFile(atPath: path) {
                    return true
                }
            }
        }
        return false
    }
}
