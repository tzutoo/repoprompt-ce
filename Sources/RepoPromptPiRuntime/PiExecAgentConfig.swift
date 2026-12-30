import Foundation

/// Configuration for headless pi discovery / Context Builder runs.
package struct PiExecAgentConfig {
    package let modelString: String?
    package let enableDebugLogging: Bool
    package let workspacePath: String?
    package let toolProfile: PiProviderRuntimeBridge.ToolProfile

    package init(
        modelString: String? = nil,
        enableDebugLogging: Bool = false,
        workspacePath: String? = nil,
        toolProfile: PiProviderRuntimeBridge.ToolProfile = .mcpOnly
    ) {
        self.modelString = modelString
        self.enableDebugLogging = enableDebugLogging
        self.workspacePath = workspacePath
        self.toolProfile = toolProfile
    }
}
