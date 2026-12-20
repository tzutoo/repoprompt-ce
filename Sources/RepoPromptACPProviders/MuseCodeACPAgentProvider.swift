import Foundation
import RepoPromptAIContracts
import RepoPromptDomainRuntime
import RepoPromptProcess

/// Muse Code's official ACP runtime provider (`muse acp`, ACP v1 over stdio).
/// Muse advertises its model picker and permission modes through the standard
/// `configOptions` contract, so the generic controller machinery applies model
/// and mode selections without provider-specific RPCs.
package struct MuseCodeACPAgentProvider: ACPAgentProvider {
    package let providerID: ACPProviderID = .museCode
    package let executablePath: String
    private let installedCommand: @Sendable () -> String?
    private let enableDebugLogging: Bool
    private let toolNames: ACPToolNameResolution

    package init(
        executablePath: String = "muse",
        installedCommand: @escaping @Sendable () -> String? = { nil },
        enableDebugLogging: Bool = false,
        toolNames: ACPToolNameResolution
    ) {
        self.executablePath = executablePath
        self.installedCommand = installedCommand
        self.enableDebugLogging = enableDebugLogging
        self.toolNames = toolNames
    }

    package func support(for _: ACPRunRequest) async throws -> ACPSupportResult {
        guard resolvedCommand() != nil else {
            throw AIProviderError.invalidConfiguration(
                detail: "Muse Code CLI not found. Install Muse Code and make `muse` available on PATH."
            )
        }
        return .supported
    }

    package func makeLaunchConfiguration(for request: ACPRunRequest) throws -> ACPLaunchConfiguration {
        guard let command = resolvedCommand() else {
            throw AIProviderError.invalidConfiguration(
                detail: "Muse Code CLI not found. Install Muse Code and make `muse` available on PATH."
            )
        }
        let identity = try ExecutableFileIdentity.captureForTrustedPathLaunch(atPath: command)
        return ACPLaunchConfiguration(
            providerID: providerID,
            command: command,
            arguments: ["acp"],
            environment: [:],
            workingDirectory: request.workspacePath,
            additionalPathHints: ["~/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"],
            enableDebugLogging: enableDebugLogging,
            expectedExecutableIdentity: identity
        )
    }

    package func makeSessionConfiguration(
        for request: ACPRunRequest,
        mcpServer _: RepoPromptMCPServerConfiguration
    ) throws -> ACPSessionConfiguration {
        let mode: ACPSessionConfiguration.Mode = if let id = request.resumeSessionID, !id.isEmpty {
            .load(existingSessionID: id)
        } else {
            .new
        }
        // `muse acp` (1.5.1) ignores editor-supplied MCP servers in session/new
        // and session/load (verified live: neither stdio nor HTTP servers are
        // contacted). Pass none rather than imply RepoPrompt tools are exposed;
        // Muse sessions run with Muse's native tools until its ACP host
        // forwards editor MCP servers.
        return try ACPSessionConfiguration(
            mode: mode,
            workingDirectory: request.workspacePath ?? FileManager.default.temporaryDirectory.path,
            mcpServers: []
        )
    }

    package func buildPromptBlocks(for message: AgentMessage, request: ACPRunRequest) throws -> [[String: Any]] {
        let systemPrompt = message.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = request.resumeSessionID == nil && !systemPrompt.isEmpty
            ? systemPrompt + "\n\n" + message.userMessage
            : message.userMessage
        return try ACPPromptContentBuilder.blocks(
            text: text,
            attachments: request.attachments,
            oracleAttachments: message.attachments
        )
    }

    package func normalizeSessionUpdate(_ payload: [String: Any], sessionID: String) -> [NormalizedAgentRuntimeEvent] {
        ACPDefaultSessionUpdateNormalizer.normalize(payload, providerID: providerID, toolNames: toolNames)
    }

    package func normalizeError(_ error: Error) -> Error {
        if error is AIProviderError { return error }
        if error is ExecutableFileIdentityError {
            return AIProviderError.invalidConfiguration(detail: error.localizedDescription)
        }
        if let runnerError = error as? CLIProcessRunnerError,
           case .commandNotFound = runnerError
        {
            return AIProviderError.invalidConfiguration(
                detail: "Muse Code CLI not found. Install Muse Code and make `muse` available on PATH."
            )
        }
        let description = error.localizedDescription
        if description.contains("log in to Muse before opening a session") {
            return AIProviderError.invalidConfiguration(
                detail: "Muse Code is not signed in. Run `muse login` in Terminal, then try again."
            )
        }
        return error
    }

    package func shouldEmitStderrLine(_: String) -> Bool {
        // Muse process stderr is diagnostic-only, never transcript content.
        false
    }

    package func stderrLineDisposition(_: String) -> ACPStderrLineDisposition {
        .diagnosticsOnly
    }

    private func resolvedCommand() -> String? {
        if let installed = installedCommand() { return installed }
        guard FileManager.default.isExecutableFile(atPath: executablePath) else { return nil }
        return executablePath
    }
}
