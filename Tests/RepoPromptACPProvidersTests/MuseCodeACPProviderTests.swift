import Foundation
import RepoPromptACPProviders
import RepoPromptAIContracts
import RepoPromptDomainRuntime
import XCTest

final class MuseCodeACPProviderTests: XCTestCase {
    private var toolNames: ACPToolNameResolution {
        ACPToolNameResolution(isRepoPromptServerIdentifier: { _ in false }, canonicalRepoPromptToolName: { _ in nil }, isRepoPromptToolNameWithServerPrefix: { _ in false })
    }

    private func provider(installed: String?) -> MuseCodeACPAgentProvider {
        MuseCodeACPAgentProvider(
            executablePath: "/definitely/missing/muse",
            installedCommand: { installed },
            toolNames: toolNames
        )
    }

    func testLaunchUsesPlainACPSubcommand() async throws {
        let provider = provider(installed: "/usr/bin/true")
        let request = ACPRunRequest(agentKind: .museCode, modelString: "muse-ember-1.1", workspacePath: "/tmp", resumeSessionID: nil, attachments: [], taskLabelKind: nil)
        let support = try await provider.support(for: request)
        XCTAssertEqual(support, .supported)
        let launch = try provider.makeLaunchConfiguration(for: request)
        XCTAssertEqual(launch.providerID, .museCode)
        XCTAssertEqual(launch.command, "/usr/bin/true")
        XCTAssertEqual(launch.arguments, ["acp"])
        XCTAssertTrue(launch.environment.isEmpty)
        XCTAssertNotNil(launch.expectedExecutableIdentity)
        XCTAssertNil(provider.preferredAuthMethodID(context: .init(authMethodIDs: ["muse-login"], environment: [:])))
    }

    func testSupportFailsClosedWhenCLIMissing() async {
        let provider = provider(installed: nil)
        let request = ACPRunRequest(agentKind: .museCode, modelString: nil, workspacePath: nil, resumeSessionID: nil, attachments: [], taskLabelKind: nil)
        do {
            _ = try await provider.support(for: request)
            XCTFail("Expected support(for:) to throw when Muse is missing")
        } catch AIProviderError.invalidConfiguration {
            // expected
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertThrowsError(try provider.makeLaunchConfiguration(for: request))
    }

    func testSessionConfigurationNeverPassesEditorMCPServers() throws {
        let provider = provider(installed: "/usr/bin/true")
        let server = RepoPromptMCPServerConfiguration(command: "/usr/bin/true")

        let newRequest = ACPRunRequest(agentKind: .museCode, modelString: nil, workspacePath: "/tmp", resumeSessionID: nil, attachments: [], taskLabelKind: nil)
        let newSession = try provider.makeSessionConfiguration(for: newRequest, mcpServer: server)
        XCTAssertEqual(newSession.mode, .new)
        XCTAssertEqual(newSession.workingDirectory, "/tmp")
        XCTAssertTrue(newSession.mcpServers.isEmpty, "muse acp ignores editor MCP servers; passing them would imply tools Muse never receives")

        let loadRequest = ACPRunRequest(agentKind: .museCode, modelString: nil, workspacePath: "/tmp", resumeSessionID: "session-123", attachments: [], taskLabelKind: nil)
        let loadSession = try provider.makeSessionConfiguration(for: loadRequest, mcpServer: server)
        XCTAssertEqual(loadSession.mode, .load(existingSessionID: "session-123"))
        XCTAssertTrue(loadSession.mcpServers.isEmpty)
    }

    func testPromptBlocksPrependSystemPromptOnlyForNewSessions() throws {
        let provider = provider(installed: "/usr/bin/true")
        let message = AgentMessage(systemPrompt: "Be terse.", userMessage: "Hello")

        let newRequest = ACPRunRequest(agentKind: .museCode, modelString: nil, workspacePath: nil, resumeSessionID: nil, attachments: [], taskLabelKind: nil)
        let newBlocks = try provider.buildPromptBlocks(for: message, request: newRequest)
        XCTAssertEqual(newBlocks.first?["text"] as? String, "Be terse.\n\nHello")

        let resumeRequest = ACPRunRequest(agentKind: .museCode, modelString: nil, workspacePath: nil, resumeSessionID: "session-123", attachments: [], taskLabelKind: nil)
        let resumeBlocks = try provider.buildPromptBlocks(for: message, request: resumeRequest)
        XCTAssertEqual(resumeBlocks.first?["text"] as? String, "Hello")
    }

    func testProcessStderrIsDiagnosticOnly() {
        let provider = provider(installed: nil)
        XCTAssertEqual(provider.stderrLineDisposition("muse acp: the host sent `usage/changed`, which has no ACP surface"), .diagnosticsOnly)
        XCTAssertFalse(provider.shouldEmitStderrLine("anything"))
    }

    func testFailedPollingRetainsWarmedRegistrySnapshot() async {
        struct FailingClient: MuseCodeACPModelDiscoveryClient {
            func discoverModels(workspacePath _: String?) async throws -> ACPDiscoveredSessionModels? {
                throw NSError(domain: "fixture", code: 1)
            }
        }
        let registry = AgentACPModelRegistry(dependencies: .init(loadAll: { [:] }, load: { _ in nil }, save: { _, _ in }, remove: { _ in }, invalidate: { _ in }))
        let model = AgentModelOption(rawValue: "muse-ember-1.1", displayName: "Muse Ember 1.1", description: nil, isPlaceholderDefault: false, isProviderDefault: false)
        _ = registry.updateDiscoveredModels(.init(options: [model], currentModelRaw: model.rawValue), for: .museCode)
        let service = MuseCodeACPModelPollingService(client: FailingClient(), registry: registry, logFailure: { _ in })
        let outcome = await service.refreshNow(workspacePath: nil)
        if case let .failed(error) = outcome {
            XCTAssertEqual((error as NSError).domain, "fixture")
            XCTAssertEqual((error as NSError).code, 1)
        } else {
            XCTFail("Expected discovery failure, got \(outcome)")
        }
        let snapshot = await service.latestSnapshot()
        XCTAssertEqual(snapshot?.models.options.map(\.rawValue), ["muse-ember-1.1"])
        XCTAssertEqual(snapshot?.isLiveDiscovery, false)
        await service.shutdown()
    }
}
