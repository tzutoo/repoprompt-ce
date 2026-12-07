import Foundation
import RepoPromptDomainRuntime

extension RepoPromptMCPServerConfiguration {
    init(name: String = Self.defaultServerName, args: [String] = [], env: [EnvironmentEntry] = []) {
        self.init(name: name, command: CLISymlinkManagerUserSpace.stableCLIPath, args: args, env: env)
    }

    static var repoPrompt: Self {
        Self(args: ["--backend", "app"])
    }
}
