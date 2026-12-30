import Foundation
import RepoPromptDomainRuntime
import RepoPromptPiRuntime
import RepoPromptPlatform

/// App-free `PiMCPHostControlling` implementation for `RepoPromptDaemonCore`.
///
/// Tracks run-scoped expected agent PIDs via `DaemonExpectedAgentPIDRegistry` (using
/// cross-platform `PlatformProcessID`) and constructs `RepoPromptMCPServerConfiguration`
/// carrying `DomainChildLaunchCarrier` environment variables so spawned `repoprompt-mcp`
/// children enter `DirectHeadlessChildBridge.run()` without custom CLI flags.
package final class DaemonPiMCPHostController: PiMCPHostControlling, Sendable {
    package typealias ServerRunningCheck = @Sendable () async -> Bool
    package typealias CarrierResolver = @Sendable (_ runID: UUID, _ clientName: String) async -> DomainChildLaunchCarrier?

    private let mcpExecutablePath: String
    private let mcpServerName: String
    private let pidRegistry: DaemonExpectedAgentPIDRegistry
    private let serverRunningCheck: ServerRunningCheck
    private let carrierResolver: CarrierResolver

    package init(
        mcpExecutablePath: String? = nil,
        mcpServerName: String = RepoPromptMCPServerConfiguration.defaultServerName,
        pidRegistry: DaemonExpectedAgentPIDRegistry = DaemonExpectedAgentPIDRegistry(),
        serverRunningCheck: @escaping ServerRunningCheck = { true },
        carrierResolver: @escaping CarrierResolver = { _, _ in DomainChildLaunchContext.current }
    ) {
        self.mcpExecutablePath = mcpExecutablePath ?? DaemonACPSessionHost.resolveDefaultMCPExecutablePath()
        self.mcpServerName = mcpServerName
        self.pidRegistry = pidRegistry
        self.serverRunningCheck = serverRunningCheck
        self.carrierResolver = carrierResolver
    }

    package func isMCPServerRunning() async -> Bool {
        await serverRunningCheck()
    }

    package func registerExpectedAgentPID(
        _ pid: PlatformProcessID,
        clientName: String,
        runID: UUID
    ) async {
        await pidRegistry.register(pid: pid, clientName: clientName, runID: runID)
    }

    package func clearExpectedAgentPID(
        _ pid: PlatformProcessID,
        clientName: String,
        runID: UUID
    ) async {
        await pidRegistry.clear(pid: pid, clientName: clientName, runID: runID)
    }

    package func repoPromptMCPConfiguration(
        for runID: UUID,
        clientName: String
    ) async -> RepoPromptMCPServerConfiguration? {
        guard await isMCPServerRunning() else {
            return nil
        }
        let carrier = await carrierResolver(runID, clientName)
        return RepoPromptMCPServerConfiguration(
            name: mcpServerName,
            command: mcpExecutablePath,
            args: [],
            env: DomainChildLaunchEnvironmentBridge.environmentEntries(for: carrier)
        )
    }
}
