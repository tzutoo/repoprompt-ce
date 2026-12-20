import Foundation
import RepoPromptACPProviders
import RepoPromptAIContracts

/// Reuse one ACP session per workspace when refreshing the signed-in model catalog.
actor MuseCodeACPControllerModelDiscoveryClient: MuseCodeACPModelDiscoveryClient {
    private var sessions = Sessions()

    func discoverModels(workspacePath: String?) async throws -> ACPDiscoveredSessionModels? {
        let poll = try sessions.begin(workspacePath: workspacePath)
        defer { poll.workspace.cleanUp() }
        let request = poll.request
        let provider = MuseCodeACPAgentProvider()
        let support = try await provider.support(for: request)
        guard support == .supported else {
            throw AIProviderError.invalidConfiguration(
                detail: support.reason ?? "Muse Code ACP is not available."
            )
        }

        let controller = try ACPAgentSessionController(provider: provider, runRequest: request)
        do {
            _ = try await controller.bootstrap()
            guard let snapshot = await controller.currentDiscoveredSessionModels(), !snapshot.options.isEmpty else {
                // Some versions omit models on load. Refresh in a new session next time.
                throw MuseCodeACPModelPollingService.DiscoveryError.noModels
            }
            let identity = await controller.currentProviderSessionIdentity()
            await controller.shutdown()
            sessions.retain(identity, for: poll)
            return snapshot
        } catch {
            await controller.shutdown()
            if ACPAgentSessionController.isAuthenticationRequired(error) {
                throw MuseCodeACPModelPollingService.DiscoveryError.signInRequired
            }
            throw error
        }
    }

    /// The project is a cache key only. Recreate an empty directory at the same private
    /// path when loading a verified session. Overlapping polls never share a directory.
    struct Sessions {
        struct Poll {
            let key: String?
            let workspace: MuseCodeTemporaryWorkspace
            let request: ACPRunRequest
        }

        private var retained: [String?: (directoryID: UUID, loadID: String)] = [:]

        mutating func begin(workspacePath: String?) throws -> Poll {
            let trimmed = workspacePath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let key = trimmed.isEmpty ? nil : URL(fileURLWithPath: trimmed, isDirectory: true).standardizedFileURL.path
            let previous = retained.removeValue(forKey: key)
            let workspace = MuseCodeTemporaryWorkspace(id: previous?.directoryID ?? UUID())
            try workspace.prepare()
            let request = ACPRunRequest(
                agentKind: .museCode,
                modelString: nil,
                workspacePath: workspace.url.path,
                resumeSessionID: previous?.loadID,
                attachments: [],
                taskLabelKind: nil
            )
            return Poll(key: key, workspace: workspace, request: request)
        }

        mutating func retain(_ identity: ACPProviderSessionIdentity, for poll: Poll) {
            guard identity.loadSessionIDConfidence == .verified,
                  let loadID = identity.loadSessionID?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !loadID.isEmpty else { return }
            retained[poll.key] = (poll.workspace.id, loadID)
        }
    }
}
