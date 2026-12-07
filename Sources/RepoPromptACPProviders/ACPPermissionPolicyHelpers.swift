import Foundation
import RepoPromptAIContracts
import RepoPromptDomainRuntime
import RepoPromptProcess

/// Provider permission-option policy for ACP approval flows. Pure and testable: the
/// controller's selection paths filter and preference-match through these helpers.
package enum ACPPermissionOptionPolicy: Sendable {
    package static func normalizedOptionValue(_ value: String?) -> String? {
        let normalized = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let normalized, !normalized.isEmpty else { return nil }
        return normalized
    }

    /// Option IDs that must never be selected by an automatic or fallback path.
    /// Grok's `enable-always-approve` is typed AllowOnce for backward compatibility, so a
    /// bare kind match would otherwise select it and broaden approval beyond the request.
    package static func denylistedAutoSelectOptionIDs(for providerID: ACPProviderID) -> Set<String> {
        switch providerID {
        case .openCode, .cursor, .antigravity:
            []
        case .devin:
            ["allow_always", "allow_always_global", "allow_server_session", "allow_server_always"]
        case .grokBuild:
            ["enable-always-approve"]
        }
    }

    package static func isAutoSelectable(optionID: String?, for providerID: ACPProviderID) -> Bool {
        guard let normalized = normalizedOptionValue(optionID) else { return false }
        return !denylistedAutoSelectOptionIDs(for: providerID).contains(normalized)
    }

    /// Overseer approval is strictly per request. ACP's `allow_once` kind is authoritative
    /// only when the option ID does not advertise a wider scope (some providers mislabel it).
    package static func overseerOneTimeAllowOptionID(
        options: [(optionID: String, kind: String)],
        providerID: ACPProviderID
    ) -> String? {
        options.first { option in
            guard let id = normalizedOptionValue(option.optionID),
                  normalizedOptionValue(option.kind) == "allow_once",
                  isAutoSelectable(optionID: id, for: providerID)
            else { return false }
            return !id.contains("always") && !id.contains("session") && !id.contains("persist") && !id.contains("global")
        }?.optionID
    }

    /// An observer's explicit decline is strictly per request, like its approval. Only a genuine
    /// one-time reject is selected; without one the caller reports `cancelled` rather than falling
    /// back to a persistent `reject_always`.
    package static func overseerOneTimeRejectOptionID(
        options: [(optionID: String, kind: String)]
    ) -> String? {
        let oneTimeRejectIDs: Set = [
            "reject_once", "reject-once", "reject", "deny_once", "deny-once", "deny"
        ]
        return options.first { option in
            guard let id = normalizedOptionValue(option.optionID),
                  !id.contains("always"), !id.contains("session"), !id.contains("persist")
            else { return false }
            switch normalizedOptionValue(option.kind) {
            case "reject_once":
                return true
            case nil, "reject":
                return oneTimeRejectIDs.contains(id)
            default:
                return false
            }
        }?.optionID
    }
}

/// Cross-platform MCP server preflight validation shared by `ACPAgentSessionAppHost`
/// and `DaemonACPSessionHost`.
package enum ACPMCPServerPreflight: Sendable {
    package static func preflight(
        in sessionConfiguration: ACPSessionConfiguration,
        verifyTrustedIdentity: Bool = false,
        fileManager: FileManager = .default
    ) throws {
        for server in sessionConfiguration.mcpServers {
            let validatedPath = try server.validateAndResolveACPLaunchCommand(
                workingDirectory: sessionConfiguration.workingDirectory,
                fileManager: fileManager
            )
            if verifyTrustedIdentity, let validatedPath {
                #if !os(Windows)
                    _ = try ExecutableFileIdentity.captureForTrustedPathLaunch(atPath: validatedPath)
                #endif
            }
        }
    }

    package static func preflight(
        in sessionConfiguration: ACPSessionConfiguration,
        environment: [String: String],
        verifyTrustedIdentity: Bool = false,
        shellLookupMode: CommandPathResolver.ShellLookupMode = .disabled,
        fileManager: FileManager = .default
    ) throws {
        for server in sessionConfiguration.mcpServers {
            let resolvedBareCommandPath = try resolvedBareACPCommandPath(
                for: server.command,
                serverName: server.name,
                environment: environment,
                shellLookupMode: shellLookupMode
            )
            let validatedPath = try server.validateAndResolveACPLaunchCommand(
                workingDirectory: sessionConfiguration.workingDirectory,
                resolvedBareCommandPath: resolvedBareCommandPath,
                fileManager: fileManager
            )
            if verifyTrustedIdentity, let validatedPath {
                #if !os(Windows)
                    _ = try ExecutableFileIdentity.captureForTrustedPathLaunch(atPath: validatedPath)
                #endif
            }
        }
    }

    package static func resolvedBareACPCommandPath(
        for command: String,
        serverName: String,
        environment: [String: String],
        shellLookupMode: CommandPathResolver.ShellLookupMode = .disabled
    ) throws -> String? {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !RepoPromptMCPServerConfiguration.isPathLikeCommand(trimmed) else { return nil }
        let resolved = CommandPathResolver.resolve(
            trimmed,
            environment: environment,
            additionalPaths: [],
            preferredBasenames: [trimmed],
            shellLookupMode: shellLookupMode
        )
        guard resolved != trimmed else {
            throw RepoPromptMCPServerConfiguration.ACPCommandValidationError.unresolvedCommand(
                serverName: serverName,
                command: trimmed
            )
        }
        return resolved
    }
}

package extension RepoPromptMCPServerConfiguration {
    func validateACPLaunchCommand(
        workingDirectory: String? = nil,
        resolvedBareCommandPath: String? = nil,
        fileManager: FileManager = .default
    ) throws {
        _ = try validateAndResolveACPLaunchCommand(
            workingDirectory: workingDirectory,
            resolvedBareCommandPath: resolvedBareCommandPath,
            fileManager: fileManager
        )
    }

    @discardableResult
    func validateAndResolveACPLaunchCommand(
        workingDirectory: String? = nil,
        resolvedBareCommandPath: String? = nil,
        fileManager: FileManager = .default
    ) throws -> String? {
        let trimmedCommand = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCommand.isEmpty else {
            throw ACPCommandValidationError.emptyCommand(serverName: name)
        }

        guard let path = Self.resolvedFilesystemPath(for: trimmedCommand, workingDirectory: workingDirectory) else {
            guard let resolvedBareCommandPath,
                  let resolvedPath = Self.resolvedFilesystemPath(for: resolvedBareCommandPath, workingDirectory: workingDirectory)
            else {
                return nil
            }
            try Self.validateACPLaunchPath(resolvedPath, serverName: name, fileManager: fileManager)
            return resolvedPath
        }

        try Self.validateACPLaunchPath(path, serverName: name, fileManager: fileManager)
        return path
    }

    static func isPathLikeCommand(_ command: String) -> Bool {
        if command.contains("/") || command.contains("\\") || command.hasPrefix("~") {
            return true
        }
        // Windows drive-letter prefixed paths such as `C:foo.exe`.
        let scalars = Array(command.unicodeScalars)
        if scalars.count >= 2,
           scalars[1] == ":",
           CharacterSet.letters.contains(scalars[0])
        {
            return true
        }
        return false
    }

    private static func isAbsoluteFilesystemPath(_ path: String) -> Bool {
        if path.hasPrefix("/") || path.hasPrefix("\\\\") {
            return true
        }
        let scalars = Array(path.unicodeScalars)
        if scalars.count >= 3,
           CharacterSet.letters.contains(scalars[0]),
           scalars[1] == ":",
           scalars[2] == "\\" || scalars[2] == "/"
        {
            return true
        }
        return false
    }

    private static func validateACPLaunchPath(_ path: String, serverName: String, fileManager: FileManager) throws {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: path, isDirectory: &isDirectory) else {
            throw ACPCommandValidationError.missingExecutable(serverName: serverName, path: path)
        }
        guard !isDirectory.boolValue, fileManager.isExecutableFile(atPath: path) else {
            throw ACPCommandValidationError.notExecutable(serverName: serverName, path: path)
        }
    }

    private static func resolvedFilesystemPath(for command: String, workingDirectory: String?) -> String? {
        let expanded = (command as NSString).expandingTildeInPath
        if isAbsoluteFilesystemPath(expanded) {
            return URL(fileURLWithPath: expanded).standardizedFileURL.path
        }
        guard isPathLikeCommand(expanded) else { return nil }
        let basePath = workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseURL = URL(
            fileURLWithPath: (basePath?.isEmpty == false ? basePath : nil) ?? FileManager.default.currentDirectoryPath,
            isDirectory: true
        )
        return URL(fileURLWithPath: expanded, relativeTo: baseURL).standardizedFileURL.path
    }

    enum ACPCommandValidationError: LocalizedError, Equatable, Sendable {
        case emptyCommand(serverName: String)
        case missingExecutable(serverName: String, path: String)
        case unresolvedCommand(serverName: String, command: String)
        case notExecutable(serverName: String, path: String)

        package var errorDescription: String? {
            switch self {
            case let .emptyCommand(serverName):
                "\(serverName) MCP command is empty. Configure a valid RepoPrompt CLI command before starting the agent."
            case let .missingExecutable(serverName, path):
                "\(serverName) MCP command does not exist at \(path). Launch RepoPrompt to refresh its CLI helper, or update the MCP command before starting the agent."
            case let .unresolvedCommand(serverName, command):
                "\(serverName) MCP command \(command) was not found in the agent launch environment. Use an absolute RepoPrompt CLI path or update PATH before starting the agent."
            case let .notExecutable(serverName, path):
                "\(serverName) MCP command is not executable at \(path). Fix the CLI helper permissions or update the MCP command before starting the agent."
            }
        }
    }
}
