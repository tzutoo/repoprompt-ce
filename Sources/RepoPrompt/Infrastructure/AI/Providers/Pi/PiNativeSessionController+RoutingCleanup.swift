import Foundation
import RepoPromptPiRuntime

/// The coordinator retains originating MCP routing cleanup on the controller before
/// start. Pi's app host performs the same retention (mirroring the ACP app adapter);
/// without this conformance the retain gate rejects every Pi launch as superseded.
extension PiNativeSessionController: MCPRunRoutingCleanupRetaining {
    func retainRoutingCleanup(_ receipt: MCPRunRoutingCleanupReceipt) -> Bool {
        guard let host = routingCleanupHost as? AppPiMCPHostController else { return false }
        return host.retainRoutingCleanup(receipt)
    }
}
