import Foundation
import RepoPromptACPProviders
import RepoPromptAIContracts
import RepoPromptClaudeProvider
import RepoPromptCodexProvider
import RepoPromptHTTPProviders
import RepoPromptPiRuntime
import RepoPromptPlatform
import RepoPromptProcess
import RepoPromptSecureStorage
import RepoPromptSettingsCore

/// Multi-provider readiness catalog exposed by `RepoPromptDaemonHost`.
///
/// Aggregates all headless-capable first-party providers (Pi Agent, Google Antigravity,
/// Codex, Claude Code, OpenCode, Devin, Grok Build, Cursor, Muse Code, and all 12 HTTP providers)
/// so resident daemon and desktop clients observe one authoritative provider surface
/// across macOS, Linux, and Windows.
public struct DaemonProviderCatalog: Sendable {
    package typealias CredentialLookup = @Sendable (SecureStorageAccount) -> String?
    package typealias PiModelRecordsProvider = @Sendable () -> [PiModelRegistry.ModelRecord]

    private let acpModelRegistry: AgentACPModelRegistry?
    private let piModelRecordsProvider: PiModelRecordsProvider
    private let preferenceStore: (any ProviderPreferenceBackingStore)?
    private let permissionStore: AgentPermissionSecureStore?
    private let credentialLookup: CredentialLookup
    private let additionalSearchPaths: [String]
    private let useDefaultSearchPaths: Bool

    public init() {
        acpModelRegistry = nil
        piModelRecordsProvider = { PiModelRegistry.resolvedRecords() }
        preferenceStore = nil
        permissionStore = nil
        credentialLookup = Self.defaultNonInteractiveCredentialLookup
        additionalSearchPaths = []
        useDefaultSearchPaths = true
    }

    package init(
        acpModelRegistry: AgentACPModelRegistry? = nil,
        piModelRecordsProvider: @escaping PiModelRecordsProvider = { PiModelRegistry.resolvedRecords() },
        preferenceStore: (any ProviderPreferenceBackingStore)? = nil,
        permissionStore: AgentPermissionSecureStore? = nil,
        credentialLookup: CredentialLookup? = nil,
        additionalSearchPaths: [String] = [],
        useDefaultSearchPaths: Bool = true
    ) {
        self.acpModelRegistry = acpModelRegistry
        self.piModelRecordsProvider = piModelRecordsProvider
        self.preferenceStore = preferenceStore
        self.permissionStore = permissionStore
        self.credentialLookup = credentialLookup ?? Self.defaultNonInteractiveCredentialLookup
        self.additionalSearchPaths = additionalSearchPaths
        self.useDefaultSearchPaths = useDefaultSearchPaths
    }

    public func currentSnapshot(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [DaemonProviderDescriptor] {
        let searchHints = resolvedSearchHints(environment: environment)

        let piDescriptor = makePiDescriptor(environment: environment, searchHints: searchHints)
        let antigravityDescriptor = makeAntigravityDescriptor(environment: environment, searchHints: searchHints)
        let codexDescriptor = makeCLIDescriptor(
            id: "codex",
            displayName: "Codex",
            kind: "cli",
            commandNames: Self.platformExecutableNames(for: "codex"),
            environment: environment,
            searchHints: searchHints,
            permissionLevel: (permissionStore?.codexPermissions() ?? SecureCodexPermissionDocument.failClosedDocument())
                .permissionLevel()
                .rawValue,
            supportsImages: true,
            supportsThinkingLevel: true,
            supportsSteer: true,
            supportsCompact: true,
            models: []
        )
        let claudeDescriptor = makeCLIDescriptor(
            id: "claude",
            displayName: "Claude Code",
            kind: "cli",
            commandNames: Self.platformExecutableNames(for: "claude"),
            environment: environment,
            searchHints: searchHints,
            permissionLevel: (permissionStore?.claudePermissions() ?? SecureClaudePermissionDocument.failClosedDocument())
                .permissionLevel()
                .rawValue,
            supportsImages: true,
            supportsThinkingLevel: true,
            supportsSteer: true,
            supportsCompact: true,
            models: []
        )
        let openCodeDescriptor = makeCLIDescriptor(
            id: "opencode",
            displayName: "OpenCode (ACP)",
            kind: "acp",
            commandNames: Self.platformExecutableNames(for: "opencode"),
            environment: environment,
            searchHints: searchHints,
            permissionLevel: (permissionStore?.openCodePermissions() ?? SecureOpenCodePermissionDocument.failClosedDocument())
                .permissionLevel()
                .rawValue,
            supportsImages: true,
            supportsThinkingLevel: false,
            supportsSteer: false,
            supportsCompact: false,
            models: acpModelDescriptors(for: .openCode)
        )
        let devinDescriptor = makeCLIDescriptor(
            id: "devin",
            displayName: "Devin (ACP)",
            kind: "acp",
            commandNames: Self.platformExecutableNames(for: "devin"),
            environment: environment,
            searchHints: searchHints,
            permissionLevel: (permissionStore?.devinPermissions() ?? SecureDevinPermissionDocument.failClosedDocument())
                .permissionLevel()
                .rawValue,
            supportsImages: true,
            supportsThinkingLevel: true,
            supportsSteer: false,
            supportsCompact: false,
            models: acpModelDescriptors(for: .devin)
        )
        let grokBuildDescriptor = makeCLIDescriptor(
            id: "grok-build",
            displayName: "Grok Build (ACP)",
            kind: "acp",
            commandNames: Self.platformExecutableNames(for: "grok"),
            environment: environment,
            searchHints: searchHints,
            permissionLevel: (permissionStore?.grokBuildPermissions() ?? SecureGrokBuildPermissionDocument.failClosedDocument())
                .permissionLevel()
                .rawValue,
            supportsImages: true,
            supportsThinkingLevel: true,
            supportsSteer: false,
            supportsCompact: false,
            models: acpModelDescriptors(for: .grokBuild)
        )
        let cursorDescriptor = makeCLIDescriptor(
            id: "cursor",
            displayName: "Cursor (ACP)",
            kind: "acp",
            commandNames: Self.platformExecutableNames(for: "cursor-agent") + Self.platformExecutableNames(for: "agent"),
            environment: environment,
            searchHints: searchHints,
            permissionLevel: (permissionStore?.cursorPermissions() ?? SecureCursorPermissionDocument.failClosedDocument())
                .permissionLevel()
                .rawValue,
            supportsImages: true,
            supportsThinkingLevel: true,
            supportsSteer: false,
            supportsCompact: false,
            models: acpModelDescriptors(for: .cursor)
        )
        let museDescriptor = makeCLIDescriptor(
            id: "muse",
            displayName: "Muse Code",
            kind: "acp",
            commandNames: Self.platformExecutableNames(for: "muse"),
            environment: environment,
            searchHints: searchHints,
            permissionLevel: (permissionStore?.museCodePermissions() ?? SecureMuseCodePermissionDocument.failClosedDocument())
                .permissionLevel()
                .rawValue,
            supportsImages: true,
            supportsThinkingLevel: false,
            supportsSteer: false,
            supportsCompact: false,
            models: acpModelDescriptors(for: .museCode)
        )

        let httpDescriptors = makeHTTPDescriptors(environment: environment)

        return [
            piDescriptor,
            antigravityDescriptor,
            codexDescriptor,
            claudeDescriptor,
            openCodeDescriptor,
            devinDescriptor,
            grokBuildDescriptor,
            cursorDescriptor,
            museDescriptor
        ] + httpDescriptors
    }

    // MARK: - Provider Builders

    private func makePiDescriptor(
        environment: [String: String],
        searchHints: [String]
    ) -> DaemonProviderDescriptor {
        let executablePath = Self.resolveExecutable(
            names: Self.platformExecutableNames(for: "pi"),
            environment: environment,
            additionalPaths: searchHints
        )
        let permissionLevel = PiAgentToolPreferences.permissionLevel(
            store: preferenceStore,
            secureStore: permissionStore
        ).rawValue
        let records = piModelRecordsProvider()
        let models = records.map { record in
            let loweredInputs = record.inputTypes.map { $0.lowercased() }
            let supportsImages = loweredInputs.isEmpty || loweredInputs.contains {
                $0 == "image" || $0.hasPrefix("image/")
            }
            return DaemonProviderModelDescriptor(
                id: record.catalogRawValue,
                displayName: record.catalogDisplayName,
                description: record.provider.isEmpty ? nil : record.provider,
                isDefault: false,
                supportsImages: supportsImages,
                thinkingLevels: record.thinkingLevels,
                contextWindow: record.contextWindow > 0 ? record.contextWindow : nil
            )
        }
        return DaemonProviderDescriptor(
            id: "pi",
            displayName: "pi",
            kind: "rpc",
            available: executablePath != nil,
            executablePath: executablePath,
            permissionLevel: permissionLevel,
            supportsImages: true,
            supportsThinkingLevel: true,
            supportsSteer: true,
            supportsCompact: true,
            models: models,
            statusDetail: executablePath == nil ? "Binary 'pi' not found in PATH" : nil
        )
    }

    private func makeAntigravityDescriptor(
        environment: [String: String],
        searchHints: [String]
    ) -> DaemonProviderDescriptor {
        let executablePath = AntigravityCLILocator.installedCommand(
            environment: environment,
            additionalPaths: searchHints
        )
        let permissionLevel = AntigravityAgentToolPreferences.permissionLevel(
            store: preferenceStore,
            secureStore: permissionStore
        ).rawValue
        let models = acpModelDescriptors(for: .antigravity)
        return DaemonProviderDescriptor(
            id: "antigravity",
            displayName: "Google Antigravity",
            kind: "acp",
            available: executablePath != nil,
            executablePath: executablePath,
            permissionLevel: permissionLevel,
            supportsImages: true,
            supportsThinkingLevel: true,
            supportsSteer: true,
            supportsCompact: false,
            models: models,
            statusDetail: executablePath == nil ? "Antigravity CLI ('agy') not found in PATH" : nil
        )
    }

    private func makeCLIDescriptor(
        id: String,
        displayName: String,
        kind: String,
        commandNames: [String],
        environment: [String: String],
        searchHints: [String],
        permissionLevel: String,
        supportsImages: Bool,
        supportsThinkingLevel: Bool,
        supportsSteer: Bool,
        supportsCompact: Bool,
        models: [DaemonProviderModelDescriptor]
    ) -> DaemonProviderDescriptor {
        let executablePath = Self.resolveExecutable(
            names: commandNames,
            environment: environment,
            additionalPaths: searchHints
        )
        let primaryName = commandNames.first ?? id
        return DaemonProviderDescriptor(
            id: id,
            displayName: displayName,
            kind: kind,
            available: executablePath != nil,
            executablePath: executablePath,
            permissionLevel: permissionLevel,
            supportsImages: supportsImages,
            supportsThinkingLevel: supportsThinkingLevel,
            supportsSteer: supportsSteer,
            supportsCompact: supportsCompact,
            models: models,
            statusDetail: executablePath == nil ? "Binary '\(primaryName)' not found in PATH" : nil
        )
    }

    private func makeHTTPDescriptors(environment: [String: String]) -> [DaemonProviderDescriptor] {
        struct HTTPProviderSpec {
            let id: String
            let displayName: String
            let envKeys: [String]
            let account: SecureStorageAccount
            let supportsImages: Bool
            let missingDetail: String
        }

        let specs: [HTTPProviderSpec] = [
            HTTPProviderSpec(
                id: "openai",
                displayName: "OpenAI",
                envKeys: ["OPENAI_API_KEY"],
                account: .openAIAPI,
                supportsImages: true,
                missingDetail: "Set OPENAI_API_KEY or configure an API key"
            ),
            HTTPProviderSpec(
                id: "anthropic",
                displayName: "Anthropic",
                envKeys: ["ANTHROPIC_API_KEY"],
                account: .anthropicAPI,
                supportsImages: true,
                missingDetail: "Set ANTHROPIC_API_KEY or configure an API key"
            ),
            HTTPProviderSpec(
                id: "openrouter",
                displayName: "OpenRouter",
                envKeys: ["OPENROUTER_API_KEY"],
                account: .openRouterAPI,
                supportsImages: true,
                missingDetail: "Set OPENROUTER_API_KEY or configure an API key"
            ),
            HTTPProviderSpec(
                id: "gemini",
                displayName: "Google Gemini",
                envKeys: ["GEMINI_API_KEY", "GOOGLE_API_KEY"],
                account: .geminiAPI,
                supportsImages: true,
                missingDetail: "Set GEMINI_API_KEY or configure an API key"
            ),
            HTTPProviderSpec(
                id: "deepseek",
                displayName: "DeepSeek",
                envKeys: ["DEEPSEEK_API_KEY"],
                account: .deepSeekAPI,
                supportsImages: false,
                missingDetail: "Set DEEPSEEK_API_KEY or configure an API key"
            ),
            HTTPProviderSpec(
                id: "groq",
                displayName: "Groq",
                envKeys: ["GROQ_API_KEY"],
                account: .groqAPI,
                supportsImages: true,
                missingDetail: "Set GROQ_API_KEY or configure an API key"
            ),
            HTTPProviderSpec(
                id: "fireworks",
                displayName: "Fireworks",
                envKeys: ["FIREWORKS_API_KEY"],
                account: .fireworksAPI,
                supportsImages: true,
                missingDetail: "Set FIREWORKS_API_KEY or configure an API key"
            ),
            HTTPProviderSpec(
                id: "grok",
                displayName: "xAI Grok",
                envKeys: ["XAI_API_KEY", "GROK_API_KEY"],
                account: .grokAPI,
                supportsImages: true,
                missingDetail: "Set XAI_API_KEY or configure an API key"
            ),
            HTTPProviderSpec(
                id: "zai",
                displayName: "Z.AI",
                envKeys: ["ZAI_API_KEY", "ZHIPU_API_KEY"],
                account: .zAIAPI,
                supportsImages: false,
                missingDetail: "Set ZAI_API_KEY or configure an API key"
            ),
            HTTPProviderSpec(
                id: "azure",
                displayName: "Azure OpenAI",
                envKeys: ["AZURE_OPENAI_API_KEY"],
                account: .azureAPI,
                supportsImages: true,
                missingDetail: "Set AZURE_OPENAI_API_KEY or configure Azure OpenAI"
            ),
            HTTPProviderSpec(
                id: "ollama",
                displayName: "Ollama",
                envKeys: ["OLLAMA_HOST", "OLLAMA_BASE_URL"],
                account: .ollamaURL,
                supportsImages: true,
                missingDetail: "Set OLLAMA_HOST or configure an Ollama URL"
            ),
            HTTPProviderSpec(
                id: "custom-openai",
                displayName: "Custom OpenAI",
                envKeys: ["CUSTOM_OPENAI_API_KEY", "CUSTOM_OPENAI_BASE_URL"],
                account: .customProviderAPI,
                supportsImages: true,
                missingDetail: "Configure a Custom OpenAI endpoint or API key"
            )
        ]

        return specs.map { spec in
            let available = hasEnvOrStoredCredential(
                envKeys: spec.envKeys,
                account: spec.account,
                environment: environment
            )
            return DaemonProviderDescriptor(
                id: spec.id,
                displayName: spec.displayName,
                kind: "http",
                available: available,
                executablePath: nil,
                permissionLevel: nil,
                supportsImages: spec.supportsImages,
                supportsThinkingLevel: false,
                supportsSteer: false,
                supportsCompact: false,
                models: [],
                statusDetail: available ? nil : spec.missingDetail
            )
        }
    }

    // MARK: - Helpers

    private func acpModelDescriptors(for providerID: ACPProviderID) -> [DaemonProviderModelDescriptor] {
        guard let snapshot = acpModelRegistry?.resolvedSnapshot(for: providerID) else {
            return []
        }
        return snapshot.options.map { option in
            let thinkingLevels = option.supportedReasoningEfforts.map(\.rawValue)
            return DaemonProviderModelDescriptor(
                id: option.rawValue,
                displayName: option.displayName,
                description: option.description,
                isDefault: option.isProviderDefault || option.rawValue == snapshot.currentModelRaw,
                supportsImages: true,
                thinkingLevels: thinkingLevels,
                contextWindow: nil
            )
        }
    }

    private func hasEnvOrStoredCredential(
        envKeys: [String],
        account: SecureStorageAccount,
        environment: [String: String]
    ) -> Bool {
        for key in envKeys {
            if let raw = environment[key]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !raw.isEmpty
            {
                return true
            }
        }
        if let value = credentialLookup(account)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !value.isEmpty
        {
            return true
        }
        return false
    }

    private func resolvedSearchHints(environment: [String: String]) -> [String] {
        guard useDefaultSearchPaths else {
            return additionalSearchPaths
        }
        return additionalSearchPaths + AntigravityCLILocator.defaultAdditionalSearchPaths(environment: environment)
    }

    private static func defaultNonInteractiveCredentialLookup(_ account: SecureStorageAccount) -> String? {
        let service = SecureKeysService()
        return try? service.getPlainValue(
            for: account,
            accessMode: .nonInteractive(reason: .backgroundAvailabilityCheck)
        )
    }

    private static func platformExecutableNames(for baseName: String) -> [String] {
        #if os(Windows)
            ["\(baseName).exe", "\(baseName).cmd", "\(baseName).bat", baseName]
        #else
            [baseName]
        #endif
    }

    private static func resolveExecutable(
        names: [String],
        environment: [String: String],
        additionalPaths: [String]
    ) -> String? {
        for name in names {
            let resolved = CommandPathResolver.resolve(
                name,
                environment: environment,
                additionalPaths: additionalPaths,
                preferredBasenames: [name],
                shellLookupMode: .disabled
            )
            if CommandPathResolver.launchability(of: resolved) == .launchable {
                return resolved
            }
        }
        return nil
    }
}
