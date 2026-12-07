import Foundation
import RepoPromptPlatform

/// Run-scoped expected agent PID registry shared across daemon ACP and Pi hosts.
///
/// Tracks spawned agent child process IDs so `MCPDomainRuntime` / `DirectHeadlessChildEndpoint`
/// can bind incoming child MCP connections back to their owning run, and provides
/// optional hooks for runtime policy integration.
package actor DaemonExpectedAgentPIDRegistry {
    package struct Registration: Hashable, Sendable {
        package let pid: PlatformProcessID
        package let clientName: String
        package let runID: UUID?

        package init(pid: PlatformProcessID, clientName: String, runID: UUID?) {
            self.pid = pid
            self.clientName = clientName
            self.runID = runID
        }
    }

    package typealias Hook = @Sendable (Registration) async -> Void

    private var activeRegistrations: Set<Registration> = []
    private let onRegister: Hook?
    private let onClear: Hook?

    package init(
        onRegister: Hook? = nil,
        onClear: Hook? = nil
    ) {
        self.onRegister = onRegister
        self.onClear = onClear
    }

    package func register(
        pid: PlatformProcessID,
        clientName: String,
        runID: UUID?
    ) async {
        let registration = Registration(pid: pid, clientName: clientName, runID: runID)
        activeRegistrations.insert(registration)
        await onRegister?(registration)
    }

    package func clear(
        pid: PlatformProcessID,
        clientName: String,
        runID: UUID?
    ) async {
        let registration = Registration(pid: pid, clientName: clientName, runID: runID)
        activeRegistrations.remove(registration)
        await onClear?(registration)
    }

    package func clearAll(forRunID runID: UUID) async {
        let matching = activeRegistrations.filter { $0.runID == runID }
        for registration in matching {
            activeRegistrations.remove(registration)
            await onClear?(registration)
        }
    }

    package func contains(
        pid: PlatformProcessID,
        clientName: String? = nil,
        runID: UUID? = nil
    ) -> Bool {
        activeRegistrations.contains { entry in
            guard entry.pid == pid else { return false }
            if let clientName, entry.clientName != clientName {
                return false
            }
            if let runID, entry.runID != runID {
                return false
            }
            return true
        }
    }

    package func snapshot() -> [Registration] {
        Array(activeRegistrations)
    }
}
