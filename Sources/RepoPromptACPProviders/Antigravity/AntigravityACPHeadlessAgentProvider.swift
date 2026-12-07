import Foundation
import RepoPromptAgentProviderContracts
import RepoPromptAIContracts
import RepoPromptDomainRuntime

/// App-free headless Antigravity ACP provider for Context Builder / MCP-only discovery.
package final class AntigravityACPHeadlessAgentProvider: HeadlessAgentProvider {
    package typealias HostFactory = @Sendable () -> any ACPAgentSessionHost
    package typealias ProviderFactory = @Sendable (AntigravityIsolatedProfile) -> AntigravityACPAgentProvider

    private let bridge: ACPHeadlessAgentProviderBridge

    package init(
        modelString: String?,
        hostFactory: @escaping HostFactory,
        providerFactory: @escaping ProviderFactory = { $0.makeProvider(includeRepoPromptMCPServer: true) }
    ) {
        let profile = AntigravityIsolatedProfile(
            agentName: "repoprompt-discovery",
            description: "Context Builder Agent"
        )
        bridge = ACPHeadlessAgentProviderBridge(
            providerName: "Google Antigravity",
            makeProvider: {
                try profile.prepare()
                return providerFactory(profile)
            },
            makeRequest: { _, _ in
                ACPRunRequest(
                    agentKind: .antigravity,
                    modelString: modelString,
                    workspacePath: profile.workspace.path,
                    resumeSessionID: nil,
                    attachments: [],
                    taskLabelKind: nil
                )
            },
            makeController: { provider, request, diagnosticSink in
                try ACPAgentSessionController(
                    provider: provider,
                    runRequest: request,
                    host: hostFactory(),
                    diagnosticSink: diagnosticSink
                )
            },
            beforePrompt: { controller, request in
                guard let model = request.modelString?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !model.isEmpty,
                      model != AgentModelDefaults.defaultModelRawValue
                else {
                    return
                }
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
        await bridge.dispose()
    }
}
