import Foundation
import RepoPromptProcess

/// Cross-platform locator for the standalone Google Antigravity (`agy`) CLI.
///
/// Supports macOS, Linux (`~/.local/bin`, `/usr/local/bin`, `/usr/bin`), and Windows
/// (`agy.exe`, `agy.cmd`, `agy.bat`) via `CommandPathResolver`, while allowing macOS
/// app callers to inject the legacy `agy_acp_server.par` fallback check separately.
package enum AntigravityCLILocator: Sendable {
    package typealias LegacyRuntimeCheck = @Sendable () -> Bool

    package static func defaultAdditionalSearchPaths(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String] {
        #if os(Windows)
            var paths: [String] = []
            if let localAppData = environment["LOCALAPPDATA"], !localAppData.isEmpty {
                paths.append("\(localAppData)\\Programs\\antigravity\\bin")
                paths.append("\(localAppData)\\Programs\\Antigravity\\bin")
            }
            if let userProfile = environment["USERPROFILE"], !userProfile.isEmpty {
                paths.append("\(userProfile)\\.local\\bin")
            }
            if let appData = environment["APPDATA"], !appData.isEmpty {
                paths.append("\(appData)\\npm")
            }
            return paths
        #elseif os(macOS)
            _ = environment
            return ["~/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
        #else
            _ = environment
            return ["~/.local/bin", "/usr/local/bin", "/usr/bin"]
        #endif
    }

    package static var defaultExecutableNames: [String] {
        #if os(Windows)
            ["agy.exe", "agy.cmd", "agy.bat", "agy"]
        #else
            ["agy"]
        #endif
    }

    package static func installedCommand(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        additionalPaths: [String]? = nil,
        executableNames: [String]? = nil
    ) -> String? {
        let searchPaths = additionalPaths ?? defaultAdditionalSearchPaths(environment: environment)
        let names = executableNames ?? defaultExecutableNames
        for name in names {
            let command = CommandPathResolver.resolve(
                name,
                environment: environment,
                additionalPaths: searchPaths,
                preferredBasenames: [name],
                shellLookupMode: .disabled
            )
            if CommandPathResolver.launchability(of: command) == .launchable {
                return command
            }
        }
        return nil
    }

    package static func isRuntimeInstalled(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        legacyRuntimeCheck: LegacyRuntimeCheck
    ) -> Bool {
        if legacyRuntimeCheck() {
            return true
        }
        return installedCommand(environment: environment) != nil
    }

    package static func isCLIInstalled(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        installedCommand(environment: environment) != nil
    }
}
