import Foundation
import RepoPromptDomainRuntime
import RepoPromptPlatform

/// App-free host boundary for Pi runtime MCP readiness, run-scoped expected-PID
/// tracking, and RepoPrompt MCP server launch configuration.
package protocol PiMCPHostControlling: Sendable {
    func isMCPServerRunning() async -> Bool
    func registerExpectedAgentPID(_ pid: PlatformProcessID, clientName: String, runID: UUID) async
    func clearExpectedAgentPID(_ pid: PlatformProcessID, clientName: String, runID: UUID) async
    func repoPromptMCPConfiguration(for runID: UUID, clientName: String) async -> RepoPromptMCPServerConfiguration?
    /// Releases any routing-cleanup receipt retained for this host. Default is a no-op;
    /// the macOS app host overrides it to clean up retained MCP run routing state.
    func cleanupRetainedRouting() async
}

package extension PiMCPHostControlling {
    func cleanupRetainedRouting() async {}
}

/// App-free observer for headless Pi runs (`PiExecAgentProvider`), supporting both
/// run-scoped MCP tool event forwarding and direct built-in tool lifecycle callbacks.
package protocol PiHeadlessToolEventObserving: Sendable {
    func startTracking(
        runID: UUID,
        clientNameHint: String,
        continuation: AsyncThrowingStream<RepoPromptDomainRuntime.AIStreamResult, Error>.Continuation
    ) async
    func stopTracking() async
    func trackToolStart(name: String, arguments: String?) async
    func trackToolFinish(name: String, success: Bool) async
}

package extension PiHeadlessToolEventObserving {
    func startTracking(
        runID: UUID,
        clientNameHint: String,
        continuation: AsyncThrowingStream<RepoPromptDomainRuntime.AIStreamResult, Error>.Continuation
    ) async {
        _ = runID
        _ = clientNameHint
        _ = continuation
    }

    func stopTracking() async {}

    func trackToolStart(name: String, arguments: String?) async {
        _ = name
        _ = arguments
    }

    func trackToolFinish(name: String, success: Bool) async {
        _ = name
        _ = success
    }
}
