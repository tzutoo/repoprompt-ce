import Foundation
import RepoPromptAgentProviderContracts
import RepoPromptAIContracts
import RepoPromptDomainRuntime

/// App-free headless Antigravity ACP provider for Context Builder / MCP-only discovery.
package final class AntigravityACPHeadlessAgentProvider: HeadlessAgentProvider {
    package typealias HostFactory = @Sendable () -> any ACPAgentSessionHost
    package typealias ProviderFactory = @Sendable () async throws -> AntigravityACPAgentProvider

    // Context Builder allocates one provider per run. Never start a second process
    // in a directory where an earlier CLI could have left files or hooks.
    private let workspace: AntigravityTemporaryWorkspace
    private let bridge: ACPHeadlessAgentProviderBridge

    package init(
        modelString: String?,
        workspace: AntigravityTemporaryWorkspace = AntigravityTemporaryWorkspace(),
        hostFactory: @escaping HostFactory,
        makeProvider: @escaping ProviderFactory = {
            AntigravityACPAgentProvider(
                executablePath: "agy_acp_server.par",
                harnessPath: nil,
                installedRuntime: { nil },
                prepareSessionHome: { try AntigravityACPAgentProvider.defaultSessionHome() },
                toolNames: ACPDefaultToolNameResolution.current,
                installedCLI: { AntigravityCLILocator.installedCommand() },
                includeRepoPromptMCPServer: true,
                operation: .contextBuilder
            )
        }
    ) {
        self.workspace = workspace
        bridge = ACPHeadlessAgentProviderBridge(
            providerName: "Google Antigravity",
            makeProvider: {
                try workspace.prepare()
                return try await makeProvider()
            },
            makeRequest: { _, _ in
                ACPRunRequest(
                    agentKind: .antigravity,
                    modelString: modelString,
                    workspacePath: workspace.url.path,
                    resumeSessionID: nil,
                    attachments: [],
                    taskLabelKind: nil
                )
            },
            makeController: { provider, request, diagnosticSink in
                // The bridge registers its task after preparing the provider. Disposal
                // may already have won during that gap.
                try workspace.requirePrepared()
                return try ACPAgentSessionController(
                    provider: provider,
                    runRequest: request,
                    host: hostFactory(),
                    diagnosticSink: diagnosticSink
                )
            },
            beforePrompt: { controller, request in
                guard let model = request.modelString?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !model.isEmpty, model != AgentModelDefaults.defaultModelRawValue else { return }
                try await controller.setSessionModel(model)
            },
            approvalPolicy: .declineUnsupported
        )
    }

    package func streamAgentMessage(
        _ message: AgentMessage,
        runID: UUID?
    ) async throws -> AsyncThrowingStream<AIStreamResult, Error> {
        try await bridge.streamAgentMessage(message, runID: runID)
    }

    package func dispose() async {
        workspace.closeAdmission()
        await bridge.dispose()
        workspace.cleanUp()
    }
}
