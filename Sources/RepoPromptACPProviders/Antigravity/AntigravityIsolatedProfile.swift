import Foundation
import RepoPromptAIContracts
import RepoPromptDomainRuntime

/// A disposable, cross-platform Antigravity profile shared by prompt-only chat
/// and MCP-only headless discovery runs.
package final class AntigravityIsolatedProfile: Sendable {
    private let root: URL
    package let agentName: String
    package let description: String
    package let instructions: String

    package var workspace: URL {
        root.appendingPathComponent("workspace", isDirectory: true)
    }

    package var url: URL {
        root.appendingPathComponent("profile", isDirectory: true)
    }

    package init(
        agentName: String,
        description: String,
        instructions: String = "",
        temporaryRoot: URL = FileManager.default.temporaryDirectory
    ) {
        root = temporaryRoot.appendingPathComponent("RepoPromptAntigravity-\(UUID().uuidString)", isDirectory: true)
        self.agentName = agentName
        self.description = description
        self.instructions = instructions
    }

    package func prepare() throws {
        let files = FileManager.default
        #if os(Windows)
            try files.createDirectory(at: root, withIntermediateDirectories: true)
        #else
            try files.createDirectory(
                at: root,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        #endif
        try files.createDirectory(at: workspace, withIntermediateDirectories: true)
        let agents = url.appendingPathComponent("antigravity-cli/agents", isDirectory: true)
        try files.createDirectory(at: agents, withIntermediateDirectories: true)
        try """
        ---
        name: \(agentName)
        description: \(description)
        tools: []
        subagent: false
        commandExecutionPolicy: off
        ---
        \(instructions)
        """.write(to: agents.appendingPathComponent("\(agentName).md"), atomically: true, encoding: .utf8)
    }

    package func makeProvider(
        includeRepoPromptMCPServer: Bool,
        toolNames: ACPToolNameResolution = ACPDefaultToolNameResolution.current,
        installedCLI: @escaping @Sendable () -> String? = { AntigravityCLILocator.installedCommand() },
        installedRuntime: @escaping @Sendable () -> (command: String, harness: String)? = { nil },
        prepareSessionHome: @escaping @Sendable () throws -> URL = { try AntigravityACPAgentProvider.defaultSessionHome() }
    ) -> AntigravityACPAgentProvider {
        AntigravityACPAgentProvider(
            executablePath: "agy_acp_server.par",
            harnessPath: nil,
            installedRuntime: installedRuntime,
            prepareSessionHome: prepareSessionHome,
            toolNames: toolNames,
            installedCLI: installedCLI,
            includeRepoPromptMCPServer: includeRepoPromptMCPServer,
            isolatedProfile: url,
            customAgentName: agentName
        )
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }
}
