import Foundation
import RepoPromptACPProviders
import RepoPromptAIContracts
import RepoPromptDaemonCore
import RepoPromptDomainRuntime
import RepoPromptPiRuntime
import RepoPromptPlatform
import RepoPromptProcess
import RepoPromptSecureStorage
import RepoPromptSettingsCore
import XCTest

private final class TestSecurePlainStringStore: SecurePlainStringStoring, @unchecked Sendable {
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

final class DaemonProviderHostAndCatalogTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("rpce-daemon-provider-tests-\(UUID().uuidString.prefix(8))", isDirectory: true)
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

    private func makeSampleCarrier(runID: UUID = UUID(), launchID: UUID = UUID()) -> DomainChildLaunchCarrier {
        DomainChildLaunchCarrier(
            runID: runID,
            launchID: launchID,
            providerIdentifier: "antigravity",
            launchTokenID: UUID(),
            credentialEnvelope: nil,
            environment: [
                DomainChildLaunchCarrier.endpointEnvironmentKey: "/tmp/rpce-child.sock",
                DomainChildLaunchCarrier.launchTokenEnvironmentKey: "launch-token-123",
                DomainChildLaunchCarrier.clientPrincipalEnvironmentKey: "antigravity-client",
                DomainChildLaunchCarrier.providerIdentifierEnvironmentKey: "antigravity",
                DomainChildLaunchCarrier.runIDEnvironmentKey: runID.uuidString,
                DomainChildLaunchCarrier.launchIDEnvironmentKey: launchID.uuidString
            ]
        )
    }

    func testDaemonACPSessionHostSatisfiesAllRequirementsAndEnforcesCarrierAndPermissions() async throws {
        #if os(Windows)
            throw XCTSkip("Executable fixture is a /bin/sh script; Windows requires a PE image")
        #endif
        let dir = try makeTempDir()
        let mcpBinary = try makeExecutable(named: "repoprompt-mcp", in: dir, permissions: 0o755)
        let worldWritableBinary = try makeExecutable(named: "untrusted-mcp", in: dir, permissions: 0o777)

        let runID = UUID()
        let carrier = makeSampleCarrier(runID: runID)
        let pidRegistry = DaemonExpectedAgentPIDRegistry()
        let secureBackend = TestSecurePlainStringStore()
        let permissionStore = AgentPermissionSecureStore(secureStrings: secureBackend)
        let modelRegistry = DaemonACPSessionHost.makeInMemoryModelRegistry()
        let publishedLog = PlatformLockedState<[(ACPProviderID, Int)]>(initialState: [])

        let host = DaemonACPSessionHost(
            applicationVersion: "2.4.0-daemon",
            mcpExecutablePath: mcpBinary.path,
            allowsModelCatalogPublication: true,
            modelRegistry: modelRegistry,
            permissionStore: permissionStore,
            pidRegistry: pidRegistry,
            carrierProvider: { carrier },
            removedNamesProvider: { _ in ["STRIP_ME"] },
            onModelsPublished: { providerID, snapshot in
                publishedLog.withLock { $0.append((providerID, snapshot.options.count)) }
            }
        )

        // 1. Metadata & model defaults.
        XCTAssertEqual(host.applicationVersion, "2.4.0-daemon")
        XCTAssertEqual(host.cursorAutoModelRaw, AgentModelDefaults.cursorAutoRawValue)
        XCTAssertEqual(host.mcpClientNameHint(for: .antigravity), "antigravity-client")
        XCTAssertEqual(host.mcpClientNameHint(for: .piAgent), "pi")
        XCTAssertEqual(host.mcpClientNameHint(for: .cursor), "Cursor")
        XCTAssertEqual(host.mcpClientNameHint(for: .devin), "rmcp")
        XCTAssertEqual(host.displayName(for: .antigravity), "Google Antigravity")
        XCTAssertEqual(host.displayName(for: .piAgent), "pi")

        // 2. MCP configuration uses DomainChildLaunchCarrier env vars, NO --daemon-endpoint flag.
        let mcpConfig = host.repoPromptMCPConfiguration
        XCTAssertEqual(mcpConfig.command, mcpBinary.path)
        XCTAssertTrue(mcpConfig.args.isEmpty, "Must rely on DomainChildLaunchCarrier env vars, not CLI flags")
        XCTAssertEqual(
            mcpConfig.environmentDictionary[DomainChildLaunchCarrier.endpointEnvironmentKey],
            "/tmp/rpce-child.sock"
        )
        XCTAssertEqual(
            mcpConfig.environmentDictionary[DomainChildLaunchCarrier.launchTokenEnvironmentKey],
            "launch-token-123"
        )
        XCTAssertEqual(
            mcpConfig.environmentDictionary[DomainChildLaunchCarrier.runIDEnvironmentKey],
            runID.uuidString
        )

        // 3. Preflight accepts trusted executable and rejects world-writable / unresolved commands.
        let validSession = ACPSessionConfiguration(
            mode: .new,
            workingDirectory: dir.path,
            mcpServers: [mcpConfig]
        )
        XCTAssertNoThrow(try host.preflightInjectedMCPServers(in: validSession))

        let bareSession = ACPSessionConfiguration(
            mode: .new,
            workingDirectory: dir.path,
            mcpServers: [RepoPromptMCPServerConfiguration(command: "repoprompt-mcp")]
        )
        XCTAssertNoThrow(try host.preflightInjectedMCPServers(in: bareSession, environment: ["PATH": dir.path]))
        XCTAssertThrowsError(try host.preflightInjectedMCPServers(in: bareSession, environment: ["PATH": ""]))

        #if !os(Windows)
            let untrustedSession = ACPSessionConfiguration(
                mode: .new,
                workingDirectory: dir.path,
                mcpServers: [RepoPromptMCPServerConfiguration(command: worldWritableBinary.path)]
            )
            XCTAssertThrowsError(try host.preflightInjectedMCPServers(in: untrustedSession)) { error in
                XCTAssertTrue(error is ExecutableFileIdentityError, "Expected ExecutableFileIdentityError, got \(error)")
            }
        #endif

        // 4. Model parameter normalization & identity.
        let param1 = ACPModelParameterSelection(
            providerID: .antigravity,
            baseModelRaw: "Gemini-Pro",
            kind: .thinking,
            configID: "thought_level",
            valueRaw: "low"
        )
        let param2 = ACPModelParameterSelection(
            providerID: .antigravity,
            baseModelRaw: "gemini-pro",
            kind: .thinking,
            configID: "thought_level",
            valueRaw: "high"
        )
        let normalizedParams = host.normalizedModelParameterSelections([param1, param2])
        XCTAssertEqual(normalizedParams.count, 1)
        XCTAssertEqual(normalizedParams.first?.valueRaw, "high")
        XCTAssertEqual(host.canonicalParameterModelRaw("Gemini-Pro", providerID: .antigravity), "gemini-pro")
        XCTAssertTrue(
            host.parameterIdentityMatches(
                param2,
                providerID: .antigravity,
                baseModelRaw: "GEMINI-PRO",
                kind: .thinking
            )
        )

        // 5. Devin & Grok helpers.
        XCTAssertTrue(host.recognizedDevinPermissionMode("accept-edits"))
        XCTAssertFalse(host.recognizedDevinPermissionMode("invalid-mode"))
        XCTAssertEqual(host.normalizedDevinPermissionMode("auto"), "auto")

        let grokRaw = host.grokCompoundRaw(base: "grok-4", effort: .high)
        XCTAssertEqual(grokRaw, "grok-4-high")
        let grokOptions = [
            AgentModelOption(
                rawValue: "grok-4",
                displayName: "Grok 4",
                description: nil,
                isPlaceholderDefault: false,
                isProviderDefault: false,
                supportedReasoningEfforts: [.high]
            ),
            AgentModelOption(
                rawValue: grokRaw,
                displayName: "Grok 4 (High)",
                description: nil,
                isPlaceholderDefault: false,
                isProviderDefault: false,
                effortVariant: .init(baseModelRaw: "grok-4", reasoningEffort: .high)
            )
        ]
        let decomposed = host.grokDecomposition(raw: grokRaw, options: grokOptions)
        XCTAssertEqual(decomposed?.base.rawValue, "grok-4")
        XCTAssertEqual(decomposed?.explicitEffort, .high)

        // 6. Model snapshot publication & retrieval.
        let discovered = ACPDiscoveredSessionModels(
            options: [
                AgentModelOption(
                    rawValue: "gemini-3-pro-high",
                    displayName: "Gemini 3 Pro (High)",
                    description: nil,
                    isPlaceholderDefault: false,
                    isProviderDefault: false
                )
            ],
            currentModelRaw: "gemini-3-pro-high"
        )
        host.publishDiscoveredModels(discovered, for: .antigravity)
        XCTAssertEqual(host.resolvedModelSnapshot(for: .antigravity)?.options.map(\.rawValue), ["gemini-3-pro-high"])
        XCTAssertEqual(publishedLog.withLock { $0.count }, 1)

        // 7. Environment filtering & carrier merge.
        let launchConfig = ACPLaunchConfiguration(
            providerID: .antigravity,
            command: mcpBinary.path,
            arguments: ["acp"],
            environment: ["KEEP_EXPLICIT": "1"],
            workingDirectory: dir.path,
            additionalPathHints: [],
            enableDebugLogging: false,
            explicitEnvironmentKeys: ["KEEP_EXPLICIT"]
        )
        let filtered = await host.filterEnvironment(
            ["STRIP_ME": "secret", "KEEP_ME": "ok"],
            launchConfiguration: launchConfig,
            kind: .antigravity
        )
        XCTAssertNil(filtered["STRIP_ME"])
        XCTAssertEqual(filtered["KEEP_ME"], "ok")
        XCTAssertEqual(filtered["KEEP_EXPLICIT"], "1")

        let merged = host.mergingCurrentCarrier(into: [
            DomainChildLaunchCarrier.launchTokenEnvironmentKey: "stale-parent-token",
            "EXISTING": "1"
        ])
        XCTAssertEqual(merged["EXISTING"], "1")
        XCTAssertEqual(merged[DomainChildLaunchCarrier.launchTokenEnvironmentKey], "launch-token-123")
        XCTAssertEqual(merged[DomainChildLaunchCarrier.endpointEnvironmentKey], "/tmp/rpce-child.sock")

        // 8. PID registration, cleanup, and finishControllerResources.
        await host.registerExpectedAgentPID(4242, clientName: "antigravity-client", runID: runID)
        let isRegistered = await pidRegistry.contains(
            pid: PlatformProcessID(rawValue: 4242),
            clientName: "antigravity-client",
            runID: runID
        )
        XCTAssertTrue(isRegistered)
        await host.finishControllerResources()
        let isStillRegistered = await pidRegistry.contains(
            pid: PlatformProcessID(rawValue: 4242),
            clientName: "antigravity-client",
            runID: runID
        )
        XCTAssertFalse(isStillRegistered)

        // 9. Strict .oneTime permission helpers & fail-closed Antigravity permission posture.
        XCTAssertTrue(host.permissionIsAutoSelectable(optionID: "allow_once", providerID: .antigravity))
        XCTAssertFalse(host.permissionIsAutoSelectable(optionID: "enable-always-approve", providerID: .grokBuild))
        XCTAssertEqual(
            host.permissionOneTimeAllow(
                options: [(optionID: "allow_always", kind: "allow_always"), (optionID: "allow_once", kind: "allow_once")],
                providerID: .antigravity
            ),
            "allow_once"
        )
        XCTAssertEqual(
            host.permissionOneTimeReject(
                options: [(optionID: "reject_always", kind: "reject_always"), (optionID: "reject_once", kind: "reject_once")]
            ),
            "reject_once"
        )
        XCTAssertEqual(host.antigravityPermissionLevel(), .autoEdit)
        XCTAssertFalse(host.allowsAntigravityFullAccess())
        XCTAssertTrue(permissionStore.setAntigravityPermissionLevel(.yolo))
        XCTAssertEqual(host.antigravityPermissionLevel(), .yolo)
        XCTAssertTrue(host.allowsAntigravityFullAccess())
    }

    func testDaemonPiMCPHostControllerLifecycleAndCarrierConfiguration() async throws {
        let dir = try makeTempDir()
        let mcpBinary = try makeExecutable(named: "repoprompt-mcp", in: dir)
        let pidRegistry = DaemonExpectedAgentPIDRegistry()
        let runID = UUID()
        let carrier = makeSampleCarrier(runID: runID)
        let runningFlag = PlatformLockedState<Bool>(initialState: true)

        let controller = DaemonPiMCPHostController(
            mcpExecutablePath: mcpBinary.path,
            pidRegistry: pidRegistry,
            serverRunningCheck: { runningFlag.withLock { $0 } },
            carrierResolver: { requestedRunID, _ in
                XCTAssertEqual(requestedRunID, runID)
                return carrier
            }
        )

        let running = await controller.isMCPServerRunning()
        XCTAssertTrue(running)

        let pid = PlatformProcessID(rawValue: 9001)
        await controller.registerExpectedAgentPID(pid, clientName: "pi", runID: runID)
        let registered = await pidRegistry.contains(pid: pid, clientName: "pi", runID: runID)
        XCTAssertTrue(registered)

        let rawConfig = await controller.repoPromptMCPConfiguration(for: runID, clientName: "pi")
        let config = try XCTUnwrap(rawConfig)
        XCTAssertEqual(config.command, mcpBinary.path)
        XCTAssertTrue(config.args.isEmpty)
        XCTAssertEqual(config.environmentDictionary[DomainChildLaunchCarrier.endpointEnvironmentKey], "/tmp/rpce-child.sock")
        XCTAssertEqual(config.environmentDictionary[DomainChildLaunchCarrier.launchTokenEnvironmentKey], "launch-token-123")

        await controller.clearExpectedAgentPID(pid, clientName: "pi", runID: runID)
        let stillRegistered = await pidRegistry.contains(pid: pid, clientName: "pi", runID: runID)
        XCTAssertFalse(stillRegistered)

        runningFlag.withLock { $0 = false }
        let stoppedConfig = await controller.repoPromptMCPConfiguration(for: runID, clientName: "pi")
        XCTAssertNil(stoppedConfig)
    }

    func testDaemonProviderCatalogDetectsAllFirstPartyProvidersAndPreservesBackwardCompatibleJSON() throws {
        let binDir = try makeTempDir()
        let piBin = try makeExecutable(named: "pi", in: binDir)
        let agyBin = try makeExecutable(named: "agy", in: binDir)
        let cursorBin = try makeExecutable(named: "cursor-agent", in: binDir)
        _ = try makeExecutable(named: "codex", in: binDir)
        _ = try makeExecutable(named: "claude", in: binDir)
        _ = try makeExecutable(named: "opencode", in: binDir)
        _ = try makeExecutable(named: "devin", in: binDir)
        _ = try makeExecutable(named: "grok", in: binDir)
        let museBin = try makeExecutable(named: "muse", in: binDir)

        let acpRegistry = DaemonACPSessionHost.makeInMemoryModelRegistry()
        _ = acpRegistry.updateDiscoveredModels(
            ACPDiscoveredSessionModels(
                options: [
                    AgentModelOption(
                        rawValue: "gemini-3-pro-high",
                        displayName: "Gemini 3 Pro (High)",
                        description: nil,
                        isPlaceholderDefault: false,
                        isProviderDefault: false
                    )
                ],
                currentModelRaw: "gemini-3-pro-high"
            ),
            for: .antigravity
        )
        let secureBackend = TestSecurePlainStringStore()
        let permissionStore = AgentPermissionSecureStore(secureStrings: secureBackend)

        let piRecords = [
            PiModelRegistry.ModelRecord(
                id: "claude-sonnet-4",
                name: "Claude Sonnet 4",
                provider: "anthropic",
                reasoning: true,
                contextWindow: 200_000,
                inputTypes: ["text", "image"],
                thinkingLevels: ["off", "low", "medium", "high"]
            )
        ]

        let catalog = DaemonProviderCatalog(
            acpModelRegistry: acpRegistry,
            piModelRecordsProvider: { piRecords },
            permissionStore: permissionStore,
            credentialLookup: { account in
                account == .ollamaURL ? "http://127.0.0.1:11434" : nil
            },
            useDefaultSearchPaths: false
        )

        let snapshot = catalog.currentSnapshot(environment: [
            "PATH": binDir.path,
            "OPENAI_API_KEY": "sk-test",
            "GEMINI_API_KEY": "gem-test",
            "CUSTOM_OPENAI_BASE_URL": "https://example.internal/v1"
        ])

        let byID = Dictionary(uniqueKeysWithValues: snapshot.map { ($0.id, $0) })

        // All 9 agentic + 12 HTTP = 21 first-party providers present.
        let expectedIDs: Set = [
            "pi", "antigravity", "codex", "claude", "opencode", "devin", "grok-build", "cursor", "muse",
            "openai", "anthropic", "openrouter", "gemini", "deepseek", "groq",
            "fireworks", "grok", "zai", "azure", "ollama", "custom-openai"
        ]
        XCTAssertEqual(Set(byID.keys), expectedIDs)

        // Verify Pi descriptor.
        let pi = try XCTUnwrap(byID["pi"])
        XCTAssertEqual(pi.kind, "rpc")
        XCTAssertTrue(pi.available)
        XCTAssertEqual(pi.executablePath, piBin.path)
        XCTAssertEqual(pi.permissionLevel, PiPermissionLevel.mcpOnly.rawValue)
        XCTAssertTrue(pi.supportsImages)
        XCTAssertTrue(pi.supportsThinkingLevel)
        XCTAssertTrue(pi.supportsSteer)
        XCTAssertTrue(pi.supportsCompact)
        XCTAssertEqual(pi.models.count, 1)
        XCTAssertEqual(pi.models.first?.id, "anthropic/claude-sonnet-4")
        XCTAssertEqual(pi.models.first?.thinkingLevels, ["off", "low", "medium", "high"])

        // Verify Antigravity descriptor.
        let agy = try XCTUnwrap(byID["antigravity"])
        XCTAssertEqual(agy.kind, "acp")
        XCTAssertTrue(agy.available)
        XCTAssertEqual(agy.executablePath, agyBin.path)
        XCTAssertEqual(agy.permissionLevel, AntigravityPermissionLevel.autoEdit.rawValue)
        XCTAssertTrue(agy.supportsSteer)
        XCTAssertEqual(agy.models.map(\.id), ["gemini-3-pro-high"])

        // Verify Muse descriptor (fail-closed .onRequest default from a fresh store).
        let muse = try XCTUnwrap(byID["muse"])
        XCTAssertEqual(muse.kind, "acp")
        XCTAssertTrue(muse.available)
        XCTAssertEqual(muse.executablePath, museBin.path)
        XCTAssertEqual(muse.permissionLevel, MuseCodePermissionLevel.onRequest.rawValue)
        XCTAssertTrue(muse.supportsImages)
        XCTAssertFalse(muse.supportsSteer)
        XCTAssertFalse(muse.supportsCompact)

        // Verify Cursor descriptor.
        let cursor = try XCTUnwrap(byID["cursor"])
        XCTAssertEqual(cursor.kind, "acp")
        XCTAssertTrue(cursor.available)
        XCTAssertEqual(cursor.executablePath, cursorBin.path)

        // Verify HTTP provider availability via env and credential store.
        XCTAssertEqual(byID["openai"]?.available, true)
        XCTAssertEqual(byID["gemini"]?.available, true)
        XCTAssertEqual(byID["ollama"]?.available, true)
        XCTAssertEqual(byID["custom-openai"]?.available, true)
        XCTAssertEqual(byID["anthropic"]?.available, false)
        XCTAssertNotNil(byID["anthropic"]?.statusDetail)

        // Backward-compatible v1 JSON decoding (only id, displayName, kind, available).
        let v1JSON = Data(#"{"id":"codex","displayName":"Codex","kind":"cli","available":true}"#.utf8)
        let decodedV1 = try JSONDecoder().decode(DaemonProviderDescriptor.self, from: v1JSON)
        XCTAssertEqual(decodedV1.id, "codex")
        XCTAssertEqual(decodedV1.displayName, "Codex")
        XCTAssertEqual(decodedV1.kind, "cli")
        XCTAssertTrue(decodedV1.available)
        XCTAssertNil(decodedV1.executablePath)
        XCTAssertNil(decodedV1.permissionLevel)
        XCTAssertFalse(decodedV1.supportsImages)
        XCTAssertTrue(decodedV1.models.isEmpty)

        // Full v2 round-trip encoding/decoding preserves all enriched fields.
        let encodedPi = try JSONEncoder().encode(pi)
        let decodedPi = try JSONDecoder().decode(DaemonProviderDescriptor.self, from: encodedPi)
        XCTAssertEqual(decodedPi, pi)
    }
}
