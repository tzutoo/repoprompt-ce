import Foundation
import RepoPromptACPProviders
import RepoPromptAIContracts
import RepoPromptDomainRuntime
import RepoPromptPlatform
import RepoPromptProcess
import RepoPromptSecureStorage
import RepoPromptSettingsCore
import XCTest

private final class InMemorySecurePlainStringStore: SecurePlainStringStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [SecureStorageAccount: String] = [:]

    func getPlainValue(for account: SecureStorageAccount, accessMode _: KeychainAccessMode) throws -> String? {
        lock.withLock { values[account] }
    }

    func savePlainValue(_ value: String, for account: SecureStorageAccount, accessMode _: KeychainAccessMode) throws {
        lock.withLock { values[account] = value }
    }

    func deletePlainValue(for account: SecureStorageAccount, accessMode _: KeychainAccessMode) throws {
        _ = lock.withLock { values.removeValue(forKey: account) }
    }
}

final class AntigravityCrossPlatformExtractionTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rpce-agy-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }
        return dir
    }

    @discardableResult
    private func makeExecutable(named name: String, in directory: URL, permissions: Int = 0o755) throws -> URL {
        let file = directory.appendingPathComponent(name)
        try "#!/bin/sh\nexit 0\n".write(to: file, atomically: true, encoding: .utf8)
        #if !os(Windows)
            try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: file.path)
        #endif
        return file
    }

    func testAntigravityCLILocatorResolvesExecutableAndRejectsNonExecutable() throws {
        let binDir = try makeTempDir()
        let agy = try makeExecutable(named: "agy", in: binDir)

        let resolved = AntigravityCLILocator.installedCommand(
            environment: ["PATH": binDir.path],
            additionalPaths: []
        )
        XCTAssertEqual(resolved, agy.path)
        XCTAssertTrue(AntigravityCLILocator.isCLIInstalled(environment: ["PATH": binDir.path]))

        let nonExecDir = try makeTempDir()
        _ = try makeExecutable(named: "agy", in: nonExecDir, permissions: 0o644)
        XCTAssertNil(
            AntigravityCLILocator.installedCommand(
                environment: ["PATH": nonExecDir.path],
                additionalPaths: []
            )
        )
    }

    func testAntigravityCLILocatorSupportsCustomExecutableNamesAndLegacyFallback() throws {
        let binDir = try makeTempDir()
        let agyCmd = try makeExecutable(named: "agy.cmd", in: binDir)

        let resolved = AntigravityCLILocator.installedCommand(
            environment: ["PATH": binDir.path],
            additionalPaths: [],
            executableNames: ["agy.exe", "agy.cmd"]
        )
        XCTAssertEqual(resolved, agyCmd.path)

        let emptyEnv = try ["PATH": makeTempDir().path]
        XCTAssertTrue(
            AntigravityCLILocator.isRuntimeInstalled(
                environment: emptyEnv,
                legacyRuntimeCheck: { true }
            )
        )
        XCTAssertFalse(
            AntigravityCLILocator.isRuntimeInstalled(
                environment: emptyEnv,
                legacyRuntimeCheck: { false }
            )
        )
    }

    func testAntigravityIsolatedProfilePreparesManifestAndCleansUpOnDeinit() throws {
        let tempRoot = try makeTempDir()
        let fakeBinDir = try makeTempDir()
        let fakeAgy = try makeExecutable(named: "agy", in: fakeBinDir)

        let createdProfileURL: URL
        do {
            let profile = AntigravityIsolatedProfile(
                agentName: "repoprompt-discovery",
                description: "Context Builder Agent",
                instructions: "Read-only discovery instructions",
                temporaryRoot: tempRoot
            )
            try profile.prepare()
            createdProfileURL = profile.url

            let agentFile = profile.url.appendingPathComponent("antigravity-cli/agents/repoprompt-discovery.md")
            let contents = try String(contentsOf: agentFile, encoding: .utf8)
            XCTAssertTrue(contents.contains("name: repoprompt-discovery"))
            XCTAssertTrue(contents.contains("tools: []"))
            XCTAssertTrue(contents.contains("subagent: false"))
            XCTAssertTrue(contents.contains("commandExecutionPolicy: off"))
            XCTAssertTrue(contents.contains("Read-only discovery instructions"))
            XCTAssertTrue(FileManager.default.fileExists(atPath: profile.workspace.path))

            let request = ACPRunRequest(
                agentKind: .antigravity,
                modelString: "gemini-3-pro",
                workspacePath: profile.workspace.path,
                resumeSessionID: nil,
                attachments: [],
                taskLabelKind: nil
            )
            let mcpServer = RepoPromptMCPServerConfiguration(command: fakeAgy.path)

            let discoveryProvider = profile.makeProvider(
                includeRepoPromptMCPServer: true,
                installedCLI: { fakeAgy.path }
            )
            let discoverySession = try discoveryProvider.makeSessionConfiguration(for: request, mcpServer: mcpServer)
            XCTAssertEqual(discoverySession.mcpServers, [mcpServer])

            let chatProvider = profile.makeProvider(
                includeRepoPromptMCPServer: false,
                installedCLI: { fakeAgy.path }
            )
            let chatSession = try chatProvider.makeSessionConfiguration(for: request, mcpServer: mcpServer)
            XCTAssertTrue(chatSession.mcpServers.isEmpty)
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: createdProfileURL.path))
    }

    func testAntigravityAgentToolPreferencesFailClosedAndPersistYoloInSecureStore() throws {
        let dir = try makeTempDir()
        let fileStore = FileBackedProviderPreferenceStore(url: dir.appendingPathComponent("prefs.json"))
        let secureBackend = InMemorySecurePlainStringStore()
        let secureStore = AgentPermissionSecureStore(secureStrings: secureBackend)

        // Default fails closed to .autoEdit when neither store has a persisted value.
        XCTAssertEqual(AntigravityAgentToolPreferences.permissionLevel(store: nil), .autoEdit)
        XCTAssertEqual(
            AntigravityAgentToolPreferences.permissionLevel(store: fileStore, secureStore: secureStore),
            .autoEdit
        )

        // Unknown raw value in file store fails closed to .autoEdit.
        fileStore.set("invalid_mode", forKey: AntigravityAgentToolPreferences.permissionLevelKey)
        XCTAssertEqual(AntigravityAgentToolPreferences.permissionLevel(store: fileStore), .autoEdit)

        // Persisting .yolo in secureStore overrides any file-store value.
        AntigravityAgentToolPreferences.setPermissionLevel(.yolo, store: fileStore, secureStore: secureStore)
        XCTAssertEqual(
            AntigravityAgentToolPreferences.permissionLevel(store: fileStore, secureStore: secureStore),
            .yolo
        )
        XCTAssertEqual(secureStore.antigravityPermissions().permissionLevel(), .yolo)

        // Revoking .yolo returns to .autoEdit.
        AntigravityAgentToolPreferences.setPermissionLevel(.autoEdit, store: fileStore, secureStore: secureStore)
        XCTAssertEqual(
            AntigravityAgentToolPreferences.permissionLevel(store: fileStore, secureStore: secureStore),
            .autoEdit
        )
    }

    func testACPPermissionPolicyHelpersAndToolNameResolution() {
        XCTAssertTrue(ACPPermissionOptionPolicy.isAutoSelectable(optionID: "allow_once", for: .antigravity))
        XCTAssertFalse(ACPPermissionOptionPolicy.isAutoSelectable(optionID: "enable-always-approve", for: .grokBuild))
        XCTAssertFalse(ACPPermissionOptionPolicy.isAutoSelectable(optionID: "allow_always_global", for: .devin))

        XCTAssertEqual(
            ACPPermissionOptionPolicy.overseerOneTimeAllowOptionID(
                options: [
                    (optionID: "allow_always", kind: "allow_always"),
                    (optionID: "allow_session", kind: "allow_once"),
                    (optionID: "allow_once", kind: "allow_once")
                ],
                providerID: .antigravity
            ),
            "allow_once"
        )
        XCTAssertEqual(
            ACPPermissionOptionPolicy.overseerOneTimeRejectOptionID(
                options: [
                    (optionID: "reject_always", kind: "reject_always"),
                    (optionID: "reject_once", kind: "reject_once")
                ]
            ),
            "reject_once"
        )
        XCTAssertNil(
            ACPPermissionOptionPolicy.overseerOneTimeRejectOptionID(
                options: [(optionID: "reject_always", kind: "reject_once")]
            )
        )

        let toolNames = ACPDefaultToolNameResolution.current
        XCTAssertTrue(toolNames.isRepoPromptServerIdentifier("RepoPromptCE"))
        XCTAssertFalse(toolNames.isRepoPromptServerIdentifier("NotRepoPromptCE"))
        XCTAssertEqual(toolNames.canonicalRepoPromptToolName("mcp__RepoPromptCE__read_file"), "read_file")
        XCTAssertTrue(toolNames.isRepoPromptToolNameWithServerPrefix("mcp__RepoPromptCE__read_file"))
        XCTAssertFalse(toolNames.isRepoPromptToolNameWithServerPrefix("read_file"))
    }

    func testProviderEnvironmentFilteringAndMCPPreflight() async throws {
        let dir = try makeTempDir()
        let execURL = try makeExecutable(named: "fake-mcp", in: dir)

        let validConfig = ACPSessionConfiguration(
            mode: .new,
            workingDirectory: dir.path,
            mcpServers: [RepoPromptMCPServerConfiguration(command: execURL.path)]
        )
        XCTAssertNoThrow(try ACPMCPServerPreflight.preflight(in: validConfig))

        let bareConfig = ACPSessionConfiguration(
            mode: .new,
            workingDirectory: dir.path,
            mcpServers: [RepoPromptMCPServerConfiguration(command: "fake-mcp")]
        )
        XCTAssertNoThrow(try ACPMCPServerPreflight.preflight(in: bareConfig, environment: ["PATH": dir.path]))
        XCTAssertThrowsError(try ACPMCPServerPreflight.preflight(in: bareConfig, environment: ["PATH": ""]))

        let launchConfig = ACPLaunchConfiguration(
            providerID: .antigravity,
            command: execURL.path,
            arguments: ["acp"],
            environment: ["EXPLICIT_KEEP": "yes", "OTHER": "ignored"],
            workingDirectory: dir.path,
            additionalPathHints: [],
            enableDebugLogging: false,
            explicitEnvironmentKeys: ["EXPLICIT_KEEP"]
        )
        let filtered = await ProviderEnvironmentFiltering.filterACP(
            ["SECRET_VAR": "123", "EXPLICIT_KEEP": "old", "SAFE_VAR": "ok"],
            launchConfiguration: launchConfig,
            for: .antigravity,
            removedNamesProvider: { _ in ["SECRET_VAR", "EXPLICIT_KEEP"] }
        )
        XCTAssertNil(filtered["SECRET_VAR"])
        XCTAssertEqual(filtered["SAFE_VAR"], "ok")
        XCTAssertEqual(filtered["EXPLICIT_KEEP"], "yes")
    }

    func testAntigravityChatProviderForwardsExpectedEventsOnly() {
        XCTAssertTrue(AntigravityChatProvider.forwardsChatEvent(.init(type: "content", text: "Hello")))
        XCTAssertTrue(AntigravityChatProvider.forwardsChatEvent(.init(type: "reasoning", text: nil, reasoning: "Thinking")))
        XCTAssertTrue(AntigravityChatProvider.forwardsChatEvent(.init(type: "message_stop", text: nil)))
        XCTAssertFalse(AntigravityChatProvider.forwardsChatEvent(.init(type: "status", text: "Session title")))
    }
}
