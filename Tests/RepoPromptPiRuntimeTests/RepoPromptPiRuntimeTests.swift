import Foundation
import RepoPromptAgentProviderContracts
import RepoPromptAIContracts
import RepoPromptDomainRuntime
import RepoPromptPiRuntime
import RepoPromptPlatform
import RepoPromptSecureStorage
import RepoPromptSettingsCore
import XCTest

private final class TestSecurePlainStringStore: SecurePlainStringStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String] = [:]

    func getPlainValue(for account: SecureStorageAccount, accessMode _: KeychainAccessMode) throws -> String? {
        lock.withLock { storage[account.identifier] }
    }

    func savePlainValue(_ value: String, for account: SecureStorageAccount, accessMode _: KeychainAccessMode) throws {
        lock.withLock { storage[account.identifier] = value }
    }

    func deletePlainValue(for account: SecureStorageAccount, accessMode _: KeychainAccessMode) throws {
        _ = lock.withLock { storage.removeValue(forKey: account.identifier) }
    }
}

private actor RecordingPiMCPHost: PiMCPHostControlling {
    var running = true
    var registeredPIDs: [(pid: PlatformProcessID, clientName: String, runID: UUID)] = []
    var clearedPIDs: [(pid: PlatformProcessID, clientName: String, runID: UUID)] = []

    func isMCPServerRunning() async -> Bool {
        running
    }

    func registerExpectedAgentPID(_ pid: PlatformProcessID, clientName: String, runID: UUID) async {
        registeredPIDs.append((pid, clientName, runID))
    }

    func clearExpectedAgentPID(_ pid: PlatformProcessID, clientName: String, runID: UUID) async {
        clearedPIDs.append((pid, clientName, runID))
    }

    func repoPromptMCPConfiguration(for _: UUID, clientName _: String) async -> RepoPromptMCPServerConfiguration? {
        nil
    }
}

final class RepoPromptPiRuntimeTests: XCTestCase {
    private func makeTempDirectory(prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testPromptImageEncoderUsesPlatformUTTypeAndEnforcesLimits() throws {
        let dir = try makeTempDirectory(prefix: "rpce-pi-img")
        defer { try? FileManager.default.removeItem(at: dir) }

        let pngURL = dir.appendingPathComponent("sample.png")
        let pngData = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        try pngData.write(to: pngURL)

        let webpURL = dir.appendingPathComponent("sample.webp")
        try Data("RIFFWEBP".utf8).write(to: webpURL)

        let unsupportedURL = dir.appendingPathComponent("notes.txt")
        try Data("plain".utf8).write(to: unsupportedURL)

        XCTAssertEqual(try PiPromptImageEncoder.mimeType(for: pngURL), "image/png")
        XCTAssertEqual(try PiPromptImageEncoder.mimeType(for: webpURL), "image/webp")
        XCTAssertThrowsError(try PiPromptImageEncoder.mimeType(for: unsupportedURL)) { error in
            XCTAssertEqual(error as? PiPromptImageEncoder.EncoderError, .unsupportedType(unsupportedURL.path))
        }

        let encoded = try PiPromptImageEncoder.encode([
            AgentFileAttachment(id: UUID(), source: .localFile(path: pngURL.path), kind: .image, fileName: "sample.png")
        ])
        XCTAssertEqual(encoded, [NativeAgentRuntimeImage(data: pngData, mimeType: "image/png")])

        let tooMany = (0 ..< (PiPromptImageEncoder.maximumImageCount + 1)).map { index in
            AgentFileAttachment(id: UUID(), source: .localFile(path: pngURL.path), kind: .image, fileName: "img\(index).png")
        }
        XCTAssertThrowsError(try PiPromptImageEncoder.encode(tooMany)) { error in
            XCTAssertEqual(
                error as? PiPromptImageEncoder.EncoderError,
                .tooManyImages(count: PiPromptImageEncoder.maximumImageCount + 1)
            )
        }
    }

    func testPiAgentToolPreferencesFailClosedAndPersistViaFileBackedStoreAndSecureStore() throws {
        let dir = try makeTempDirectory(prefix: "rpce-pi-prefs")
        defer { try? FileManager.default.removeItem(at: dir) }

        let prefStore = FileBackedProviderPreferenceStore(
            url: dir.appendingPathComponent("provider-preferences.json")
        )
        let secureStore = AgentPermissionSecureStore(
            secureStrings: TestSecurePlainStringStore(),
            notificationCenter: NotificationCenter()
        )

        // Defaults fail closed to .mcpOnly.
        XCTAssertEqual(PiAgentToolPreferences.permissionLevel(store: prefStore), .mcpOnly)
        XCTAssertEqual(PiAgentToolPreferences.permissionLevel(store: prefStore, secureStore: secureStore), .mcpOnly)

        // Persists via injected secure store without ambient UserDefaults.
        PiAgentToolPreferences.setPermissionLevel(.readOnly, store: prefStore, secureStore: secureStore)
        XCTAssertEqual(PiAgentToolPreferences.permissionLevel(store: prefStore, secureStore: secureStore), .readOnly)

        // Thinking effort persists per model slug via FileBackedProviderPreferenceStore.
        PiAgentToolPreferences.setLastUsedThinkingEffort(.high, forModelRaw: "openai/gpt-5", store: prefStore)
        let reloadedPrefStore = FileBackedProviderPreferenceStore(
            url: dir.appendingPathComponent("provider-preferences.json")
        )
        XCTAssertEqual(
            PiAgentToolPreferences.lastUsedThinkingEffort(forModelRaw: "openai/gpt-5", store: reloadedPrefStore),
            .high
        )
        XCTAssertEqual(
            PiAgentToolPreferences.lastUsedThinkingEffort(store: reloadedPrefStore),
            .high
        )
    }

    func testPiModelAndCommandRegistriesPersistViaFileBackedStore() throws {
        let dir = try makeTempDirectory(prefix: "rpce-pi-reg")
        defer { try? FileManager.default.removeItem(at: dir) }
        defer {
            PiModelRegistry.configureBackingStore(nil)
            PiCommandRegistry.configureBackingStore(nil)
        }

        let prefsURL = dir.appendingPathComponent("provider-preferences.json")
        let store1 = FileBackedProviderPreferenceStore(url: prefsURL)
        PiModelRegistry.configureBackingStore(store1)
        PiCommandRegistry.configureBackingStore(store1)

        let record = PiModelRegistry.ModelRecord(
            id: "claude-sonnet-4-5",
            name: "Claude Sonnet 4.5",
            provider: "anthropic",
            reasoning: true,
            contextWindow: 200_000,
            inputTypes: ["text", "image"],
            thinkingLevels: ["off", "low", "high"]
        )
        XCTAssertTrue(PiModelRegistry.update(records: [record]))
        XCTAssertTrue(PiCommandRegistry.update(commands: [
            PiProviderRuntimeBridge.DiscoveredCommand(name: "mcp", description: "MCP tools", source: "extension")
        ]))

        // Reconfigure with a fresh FileBackedProviderPreferenceStore instance to verify reload from disk.
        let store2 = FileBackedProviderPreferenceStore(url: prefsURL)
        PiModelRegistry.configureBackingStore(store2)
        PiCommandRegistry.configureBackingStore(store2)

        XCTAssertEqual(PiModelRegistry.resolvedRecords(), [record])
        XCTAssertEqual(PiModelRegistry.reasoningEffortOptions(forRaw: "anthropic/claude-sonnet-4-5"), [.none, .low, .high])
        XCTAssertEqual(PiCommandRegistry.resolvedCommands().map(\.name), ["mcp"])
    }

    func testPiApprovalGateFailsClosedForNonFullAccessLevels() {
        XCTAssertTrue(PiPermissionLevel.mcpOnly.loadsInteractiveApprovalGate)
        XCTAssertTrue(PiPermissionLevel.readOnly.loadsInteractiveApprovalGate)
        XCTAssertFalse(PiPermissionLevel.fullAccess.loadsInteractiveApprovalGate)

        let gateSource = PiProviderRuntimeBridge.ApprovalGate.extensionSource()
        XCTAssertTrue(gateSource.contains("ctx.hasUI"))
        XCTAssertTrue(gateSource.contains("ctx.ui.confirm"))
        XCTAssertTrue(gateSource.contains("block: true"))
    }

    func testPiNativeSessionControllerHandshakeApprovalAndExpectedPIDRegistration() async throws {
        let dir = try makeTempDirectory(prefix: "rpce-pi-ctrl")
        defer { try? FileManager.default.removeItem(at: dir) }

        let scriptURL = dir.appendingPathComponent("fake-pi.sh")
        let script = """
        #!/bin/sh
        while IFS= read -r line; do
          case "$line" in
            *'"type":"get_state"'*)
              req_id=$(printf '%s' "$line" | sed -n 's/.*"id":"\\([^"]*\\)".*/\\1/p')
              printf '{"type":"response","id":"%s","command":"get_state","success":true,"data":{"sessionId":"pi-test-sess-1"}}\\n' "$req_id"
              ;;
            *'"type":"prompt"'*)
              req_id=$(printf '%s' "$line" | sed -n 's/.*"id":"\\([^"]*\\)".*/\\1/p')
              printf '{"type":"response","id":"%s","command":"prompt","success":true}\\n' "$req_id"
              printf '{"type":"agent_start"}\\n'
              printf '{"type":"extension_ui_request","id":"gate-1","method":"confirm","title":"Allow pi bash?","message":"Run ls"}\\n'
              ;;
            *'"type":"extension_ui_response"'*)
              printf '{"type":"message_update","assistantMessageEvent":{"type":"text_delta","contentIndex":0,"delta":"done"}}\\n'
              printf '{"type":"agent_settled"}\\n'
              ;;
            *'"type":"get_session_stats"'*)
              req_id=$(printf '%s' "$line" | sed -n 's/.*"id":"\\([^"]*\\)".*/\\1/p')
              printf '{"type":"response","id":"%s","command":"get_session_stats","success":true,"data":{"cost":0}}\\n' "$req_id"
              ;;
            *)
              req_id=$(printf '%s' "$line" | sed -n 's/.*"id":"\\([^"]*\\)".*/\\1/p')
              if [ -n "$req_id" ]; then
                printf '{"type":"response","id":"%s","command":"noop","success":true,"data":{}}\\n' "$req_id"
              fi
              ;;
          esac
        done
        """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let mcpHost = RecordingPiMCPHost()
        let runID = UUID()
        let controller = PiNativeSessionController(
            options: .init(
                executableURL: scriptURL,
                workingDirectory: dir,
                expectedPIDMCPClientName: PiProviderRuntimeBridge.mcpClientName,
                mcpHost: mcpHost,
                toolProfile: .mcpOnly,
                loadsApprovalGate: true,
                suppressDeterminismFlags: true
            ),
            runID: runID
        )
        await controller.ensureEventsStreamReady()
        let stream = await controller.events

        let ref = try await controller.startOrResume(
            existingSessionID: nil,
            model: nil,
            effortLevel: nil,
            systemPromptOverride: nil
        )
        XCTAssertEqual(ref.sessionID, "pi-test-sess-1")

        let registered = await mcpHost.registeredPIDs
        XCTAssertEqual(registered.count, 1)
        XCTAssertEqual(registered.first?.clientName, PiProviderRuntimeBridge.mcpClientName)
        XCTAssertEqual(registered.first?.runID, runID)
        XCTAssertGreaterThan(registered.first?.pid.rawValue ?? 0, 0)

        let turnID = try await controller.sendUserMessage("hi")
        var sawApprovalID: String?
        var streamedText = ""
        var completedTurnID: UUID?

        for await event in stream {
            switch event {
            case let .approvalRequest(request):
                if case let .piExtensionUI(id) = request.requestID {
                    sawApprovalID = id
                    await controller.respondToPermissionRequest(id: id, decision: .accept)
                }
            case let .stream(chunk) where chunk.type == "content":
                streamedText += chunk.text ?? ""
            case let .turnCompleted(id, _):
                completedTurnID = id
            default:
                break
            }
            if completedTurnID != nil { break }
        }

        XCTAssertEqual(sawApprovalID, "gate-1")
        XCTAssertEqual(streamedText, "done")
        XCTAssertEqual(completedTurnID, turnID)

        await controller.shutdown()
    }
}
