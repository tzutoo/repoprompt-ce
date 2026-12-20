import Foundation
import RepoPromptACPProviders
import RepoPromptAgentProviderContracts
import RepoPromptAIContracts
import RepoPromptDomainRuntime
import RepoPromptProcess

extension MuseCodeACPAgentProvider {
    init() {
        self.init(
            executablePath: "muse",
            installedCommand: { MuseCodeCLILocator.installedCommand() },
            enableDebugLogging: AgentRuntimeProviderService.enableDebugLogging,
            toolNames: ACPAppToolNameResolution.current
        )
    }
}

/// A private working directory for noninteractive ACP. It keeps project hooks out of
/// startup without changing the installed CLI's global settings.
final class MuseCodeTemporaryWorkspace {
    let id: UUID
    let url: URL
    private let lock = NSLock()
    private enum State { case unused, prepared, retiring, closed }
    private var state = State.unused

    init(id: UUID = UUID()) {
        self.id = id
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("RepoPromptMuseCode-\(id.uuidString)", isDirectory: true)
    }

    func prepare() throws {
        try lock.withLock {
            guard state == .unused else {
                throw AIProviderError.invalidConfiguration(detail: "Start a new Muse Code run to use a fresh directory.")
            }
            try FileManager.default.createDirectory(
                at: url,
                withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700]
            )
            state = .prepared
        }
    }

    func closeAdmission() {
        lock.withLock {
            switch state {
            case .unused: state = .closed
            case .prepared: state = .retiring
            case .retiring, .closed: break
            }
        }
    }

    func requirePrepared() throws {
        guard lock.withLock({ state == .prepared }) else { throw CancellationError() }
    }

    func cleanUp() {
        lock.withLock {
            let owned = state == .prepared || state == .retiring
            state = .closed
            guard owned else { return }
            try? FileManager.default.removeItem(at: url)
        }
    }

    deinit {
        cleanUp()
    }
}

final class MuseCodeACPHeadlessAgentProvider: HeadlessAgentProvider {
    // Context Builder allocates one provider per run. Never start a second process
    // in a directory where an earlier CLI could have left files or hooks.
    private let workspace: MuseCodeTemporaryWorkspace
    private let bridge: ACPHeadlessAgentProviderBridge

    init(
        modelString: String?,
        workspace: MuseCodeTemporaryWorkspace = MuseCodeTemporaryWorkspace(),
        makeProvider: @escaping () async throws -> MuseCodeACPAgentProvider = {
            MuseCodeACPAgentProvider()
        }
    ) {
        self.workspace = workspace
        bridge = ACPHeadlessAgentProviderBridge(
            providerName: "Muse Code",
            makeProvider: {
                try workspace.prepare()
                return try await makeProvider()
            },
            makeRequest: { _, _ in
                ACPRunRequest(
                    agentKind: .museCode,
                    modelString: modelString,
                    workspacePath: workspace.url.path,
                    resumeSessionID: nil,
                    attachments: [],
                    taskLabelKind: nil
                )
            },
            makeController: { provider, request, diagnosticSink in
                try workspace.requirePrepared()
                return try ACPAgentSessionController(
                    provider: provider,
                    runRequest: request,
                    host: ACPAgentSessionAppHost(allowsModelCatalogPublication: false),
                    diagnosticSink: diagnosticSink
                )
            },
            beforePrompt: { controller, request in
                guard let model = request.modelString?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !model.isEmpty, model != AgentModel.defaultModel.rawValue else { return }
                try await controller.setSessionModel(model)
            },
            approvalPolicy: .declineUnsupported
        )
    }

    func streamAgentMessage(_ message: AgentMessage, runID: UUID?) async throws -> AsyncThrowingStream<AIStreamResult, Error> {
        try await bridge.streamAgentMessage(message, runID: runID)
    }

    func dispose() async {
        workspace.closeAdmission()
        await bridge.dispose()
        workspace.cleanUp()
    }
}

enum MuseCodeCLILocator {
    static func installedCommand(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        let command = CommandPathResolver.resolve(
            "muse",
            environment: environment,
            additionalPaths: ["~/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"],
            preferredBasenames: ["muse"],
            shellLookupMode: .disabled
        )
        guard CommandPathResolver.launchability(of: command) == .launchable else { return nil }
        return command
    }

    static func isInstalled() -> Bool {
        installedCommand() != nil
    }
}
