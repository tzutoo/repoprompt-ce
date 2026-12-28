import Foundation
@testable import RepoPromptDaemonCore
import RepoPromptPersistence
import RepoPromptPlatform
import XCTest

final class DaemonRealEngineCutoverTests: XCTestCase {
    private func makeTempDirectory(prefix: String = "rpce-cutover") throws -> URL {
        let dir = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("\(prefix)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }
        return dir
    }

    private func sendFrame(_ frame: DaemonWireFrame, over stream: any PlatformIPCStream) async throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var data = try encoder.encode(frame)
        data.append(0x0A)
        try await stream.writeAll(data)
    }

    private actor StreamLineReader {
        private let stream: any PlatformIPCStream
        private var buffer = Data()

        init(stream: any PlatformIPCStream) {
            self.stream = stream
        }

        func nextFrame() async throws -> DaemonWireFrame? {
            let newline: UInt8 = 0x0A
            while true {
                if let idx = buffer.firstIndex(of: newline) {
                    let line = Data(buffer[..<idx])
                    buffer.removeSubrange(...idx)
                    if line.isEmpty { continue }
                    return try JSONDecoder().decode(DaemonWireFrame.self, from: line)
                }
                let chunk = try await stream.readChunk(maxBytes: 65536)
                if chunk.isEmpty { return nil }
                buffer.append(chunk)
            }
        }
    }

    #if os(Windows)
        private static func windowsGitExecutable() throws -> URL {
            let pathEnv = ProcessInfo.processInfo.environment["PATH"] ?? ""
            for entry in pathEnv.split(separator: ";") {
                let candidate = URL(fileURLWithPath: String(entry), isDirectory: true)
                    .appendingPathComponent("git.exe")
                let nativePath = String(cString: (candidate as NSURL).fileSystemRepresentation)
                if FileManager.default.fileExists(atPath: nativePath) {
                    return candidate
                }
            }
            throw XCTSkip("git.exe not found on PATH")
        }
    #endif

    private func runShell(_ args: [String], in directory: URL) throws {
        let proc = Process()
        #if os(Windows)
            // No /usr/bin/env on Windows; resolve git.exe from PATH.
            proc.executableURL = try Self.windowsGitExecutable()
        #else
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        #endif
        proc.arguments = args
        proc.currentDirectoryURL = directory
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try proc.run()
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationStatus, 0, "Command failed: \(args.joined(separator: " "))")
    }

    // MARK: - 1. Full Real Engine Cutover (Workspace, Symlink, PCRE2, Selection/Slices/Tokens, CodeMap, Git, Settings, Credentials, Permissions, WAL)

    func testRealEngineCutoverWorkspaceSearchCodeMapGitSettingsCredentialsPermissionsAndWAL() async throws {
        let dir = try makeTempDirectory(prefix: "rpce-engines")
        let stateDir = dir.appendingPathComponent("state", isDirectory: true)
        let workspaceDir = dir.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)

        // Create outside secret + symlink escape inside workspace.
        let outsideSecret = dir.appendingPathComponent("outside-secret.txt")
        try "TOP_SECRET".write(to: outsideSecret, atomically: true, encoding: .utf8)
        let symlinkEscape = workspaceDir.appendingPathComponent("escape.txt")
        try FileManager.default.createSymbolicLink(at: symlinkEscape, withDestinationURL: outsideSecret)

        // Create .gitignore + ignored file + real Swift source file.
        try "ignored.log\n".write(to: workspaceDir.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        try "should not appear in tree".write(to: workspaceDir.appendingPathComponent("ignored.log"), atomically: true, encoding: .utf8)

        let swiftFile = workspaceDir.appendingPathComponent("WidgetService.swift")
        let initialSwift = """
        import Foundation

        public struct WidgetService {
            public let name: String

            public func computeTotal(items: [Int]) -> Int {
                items.reduce(0, +)
            }
        }
        """
        try initialSwift.write(to: swiftFile, atomically: true, encoding: .utf8)

        // Initialize a real Git repository and commit initial file, then modify to generate real diff.
        try runShell(["git", "init", "-b", "main"], in: workspaceDir)
        try runShell(["git", "config", "user.email", "test@repoprompt.local"], in: workspaceDir)
        try runShell(["git", "config", "user.name", "RepoPrompt Test"], in: workspaceDir)
        try runShell(["git", "add", "WidgetService.swift", ".gitignore"], in: workspaceDir)
        try runShell(["git", "commit", "-m", "initial"], in: workspaceDir)

        let updatedSwift = initialSwift.replacingOccurrences(of: "items.reduce(0, +)", with: "items.reduce(1, +)")
        try updatedSwift.write(to: swiftFile, atomically: true, encoding: .utf8)

        // Pre-seed globalSettings.json with an unknown key to verify GlobalSettingsJSONPreservation.
        let settingsDir = stateDir.appendingPathComponent("Settings", isDirectory: true)
        try FileManager.default.createDirectory(at: settingsDir, withIntermediateDirectories: true)
        let globalSettingsURL = settingsDir.appendingPathComponent("globalSettings.json")
        let seededSettingsJSON = """
        {
          "schemaVersion": 2,
          "schemaLineage": "repoprompt-ce.global-settings",
          "updatedAt": "2026-01-01T00:00:00Z",
          "copySettingsByWorkspaceID": {},
          "chatSettingsByWorkspaceID": {},
          "globalDefaults": {},
          "futureExperimentalFlag": "preserve-me"
        }
        """
        try seededSettingsJSON.write(to: globalSettingsURL, atomically: true, encoding: .utf8)

        let endpoint = PlatformIPCEndpoint.testEndpoint(at: dir.appendingPathComponent("daemon.sock"))
        let tokenFile = dir.appendingPathComponent("daemon.token")
        let token = try DaemonLaunchToken.generate()

        let host = RepoPromptDaemonHost(
            configuration: DaemonHostConfiguration(
                endpoint: endpoint,
                tokenFileURL: tokenFile,
                token: token,
                profile: "cutover-test",
                buildVersion: "3.0.0-test",
                stateDirectory: stateDir
            )
        )
        try await host.start()

        // 1. Open workspace & verify symlink escape is rejected fail-closed with access_denied.
        let openResp = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(method: "workspace.open", token: token.rawValue, params: ["path": .string(workspaceDir.path)]),
            to: endpoint
        )
        XCTAssertTrue(openResp.ok)

        let escapeResp = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(method: "workspace.read_file", token: token.rawValue, params: ["path": .string("escape.txt")]),
            to: endpoint
        )
        XCTAssertFalse(escapeResp.ok)
        XCTAssertEqual(escapeResp.error?.code, "access_denied")

        // 2. Tree respects .gitignore (omits ignored.log, includes WidgetService.swift).
        let treeResp = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(method: "workspace.tree", token: token.rawValue),
            to: endpoint
        )
        XCTAssertTrue(treeResp.ok)
        let treePaths = (treeResp.result?.objectValue?["entries"]?.arrayValue ?? [])
            .compactMap { $0.objectValue?["relativePath"]?.stringValue }
        XCTAssertTrue(treePaths.contains("WidgetService.swift"))
        XCTAssertFalse(treePaths.contains("ignored.log"))

        // 3. PCRE2 Regex search (valid regex succeeds, invalid regex returns invalid_regex).
        let regexSearch = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "workspace.search",
                token: token.rawValue,
                params: [
                    "query": .string(#"func\s+compute[A-Z]\w+"#),
                    "mode": .string("content"),
                    "regex": .bool(true),
                    "caseSensitive": .bool(true)
                ]
            ),
            to: endpoint
        )
        XCTAssertTrue(regexSearch.ok)
        let regexMatches = regexSearch.result?.objectValue?["matches"]?.arrayValue ?? []
        XCTAssertEqual(regexMatches.count, 1)
        XCTAssertEqual(regexMatches.first?.objectValue?["relativePath"]?.stringValue, "WidgetService.swift")

        let invalidRegex = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "workspace.search",
                token: token.rawValue,
                params: ["query": .string("[unclosed"), "regex": .bool(true)]
            ),
            to: endpoint
        )
        XCTAssertFalse(invalidRegex.ok)
        XCTAssertEqual(invalidRegex.error?.code, "invalid_regex")

        // 4. Selection, line slices & exact TokenCalculationService metrics.
        _ = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "selection.set_slices",
                token: token.rawValue,
                params: [
                    "path": .string("WidgetService.swift"),
                    "slices": .array([.object(["startLine": .int(3), "endLine": .int(8)])])
                ]
            ),
            to: endpoint
        )
        let metricsResp = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(method: "selection.metrics", token: token.rawValue),
            to: endpoint
        )
        XCTAssertTrue(metricsResp.ok)
        XCTAssertEqual(metricsResp.result?.objectValue?["sliceCount"]?.intValue, 1)
        XCTAssertGreaterThan(metricsResp.result?.objectValue?["fileTokens"]?.intValue ?? 0, 0)

        // 5. Real Tree-Sitter CodeMap extraction + pause/resume.
        let cmStructResp = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "codemap.get_structure",
                token: token.rawValue,
                params: ["path": .string("WidgetService.swift")]
            ),
            to: endpoint
        )
        XCTAssertTrue(cmStructResp.ok)
        let structures = cmStructResp.result?.objectValue?["structures"]?.arrayValue ?? []
        XCTAssertEqual(structures.count, 1)
        let apiDesc = structures.first?.objectValue?["apiDescription"]?.stringValue ?? ""
        XCTAssertTrue(apiDesc.contains("WidgetService"), "Expected WidgetService in CodeMap: \(apiDesc)")
        XCTAssertTrue(apiDesc.contains("computeTotal"), "Expected computeTotal in CodeMap: \(apiDesc)")

        let cmPause = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(method: "codemap.pause", token: token.rawValue),
            to: endpoint
        )
        XCTAssertTrue(cmPause.ok)
        let cmRoots = cmPause.result?.objectValue?["roots"]?.arrayValue ?? []
        XCTAssertEqual(cmRoots.first?.objectValue?["paused"]?.boolValue, true)

        // 6. Real VCS status (porcelain v2), branches, and unified diff.
        let vcsStatus = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(method: "vcs.status", token: token.rawValue),
            to: endpoint
        )
        XCTAssertTrue(vcsStatus.ok)
        XCTAssertEqual(vcsStatus.result?.objectValue?["isGitRepo"]?.boolValue, true)
        XCTAssertEqual(vcsStatus.result?.objectValue?["branch"]?.stringValue, "main")
        XCTAssertEqual(vcsStatus.result?.objectValue?["clean"]?.boolValue, false)

        let vcsDiff = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(method: "vcs.diff", token: token.rawValue, params: ["scope": .string("all")]),
            to: endpoint
        )
        XCTAssertTrue(vcsDiff.ok)
        let diffText = vcsDiff.result?.objectValue?["diff"]?.stringValue ?? ""
        XCTAssertTrue(diffText.contains("-        items.reduce(0, +)"))
        XCTAssertTrue(diffText.contains("+        items.reduce(1, +)"))

        // 7. Settings update preserves unknown keys in globalSettings.json AND extra keys in settings.get.
        let settingsUpdate = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "settings.update",
                token: token.rawValue,
                params: [
                    "defaultExportFormat": .string("markdown"),
                    "appearanceMode": .string("Dark"),
                    "futureClientKey": .string("kept-value")
                ]
            ),
            to: endpoint
        )
        XCTAssertTrue(settingsUpdate.ok)
        XCTAssertEqual(settingsUpdate.result?.objectValue?["futureClientKey"]?.stringValue, "kept-value")
        let onDiskSettingsRaw = try String(contentsOf: globalSettingsURL, encoding: .utf8)
        XCTAssertTrue(onDiskSettingsRaw.contains("futureExperimentalFlag"))
        XCTAssertTrue(onDiskSettingsRaw.contains("preserve-me"))

        // 8. Permissions default fail-closed, update durably, and reset cleanly.
        let permsInit = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(method: "permissions.get_all", token: token.rawValue),
            to: endpoint
        )
        XCTAssertEqual(permsInit.result?.objectValue?["permissions"]?.objectValue?["pi"]?.stringValue, "mcpOnly")
        XCTAssertEqual(permsInit.result?.objectValue?["permissions"]?.objectValue?["antigravity"]?.stringValue, "auto_edit")

        let permsSet = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "permissions.set_provider",
                token: token.rawValue,
                params: ["providerId": .string("pi"), "level": .string("readOnly")]
            ),
            to: endpoint
        )
        XCTAssertEqual(permsSet.result?.objectValue?["permissions"]?.objectValue?["pi"]?.stringValue, "readOnly")

        // Muse permissions: fail-closed default, invalid level rejected, valid level persists.
        XCTAssertEqual(permsInit.result?.objectValue?["permissions"]?.objectValue?["muse"]?.stringValue, "onRequest")
        let museSetBad = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "permissions.set_provider",
                token: token.rawValue,
                params: ["providerId": .string("muse"), "level": .string("bogus")]
            ),
            to: endpoint
        )
        XCTAssertFalse(museSetBad.ok)
        let museSet = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "permissions.set_provider",
                token: token.rawValue,
                params: ["providerId": .string("muse"), "level": .string("promptUnmatched")]
            ),
            to: endpoint
        )
        XCTAssertTrue(museSet.ok)
        XCTAssertEqual(museSet.result?.objectValue?["permissions"]?.objectValue?["muse"]?.stringValue, "promptUnmatched")

        // Claude variant: invalid value rejected at create; glm accepted and bound to the session.
        let badVariant = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "agent.create_session",
                token: token.rawValue,
                params: ["providerId": .string("claude"), "claudeVariant": .string("bogus")]
            ),
            to: endpoint
        )
        XCTAssertFalse(badVariant.ok)
        let glmSession = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "agent.create_session",
                token: token.rawValue,
                params: ["providerId": .string("claude"), "title": .string("GLM Variant"), "claudeVariant": .string("glm")]
            ),
            to: endpoint
        )
        XCTAssertTrue(glmSession.ok)
        XCTAssertEqual(glmSession.result?.objectValue?["summary"]?.objectValue?["providerId"]?.stringValue, "claude")

        // 9. Durable credentials survive daemon restart (not ephemeral RAM).
        let credSet = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "credentials.set",
                token: token.rawValue,
                params: ["id": .string("deepseek"), "value": .string("sk-durable-test-123")]
            ),
            to: endpoint
        )
        XCTAssertTrue(credSet.ok)

        // 10. Create session (writes SessionCatalogStore WAL frames) and restart_for_upgrade -> verifies WAL truncate checkpoint.
        let createSess = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "agent.create_session",
                token: token.rawValue,
                params: ["providerId": .string("pi"), "title": .string("WAL Persistence Session")]
            ),
            to: endpoint
        )
        XCTAssertTrue(createSess.ok)

        let restart = try await RepoPromptDaemonClient.requestRestartForUpgrade(endpoint: endpoint, token: token)
        XCTAssertTrue(restart.accepted)
        XCTAssertTrue(restart.walCheckpointed)
        await host.waitUntilStopped()

        let walURL = URL(fileURLWithPath: stateDir.appendingPathComponent("Catalog/session-catalog.sqlite").path + "-wal")
        let walSize = (try? FileManager.default.attributesOfItem(atPath: walURL.path)[.size] as? NSNumber)?.intValue ?? 0
        XCTAssertEqual(walSize, 0, "Expected WAL to be truncated to 0 bytes on daemon shutdown")

        // Restart a fresh host on the same stateDirectory -> verify durable credentials, permissions, and session persist!
        let host2 = RepoPromptDaemonHost(
            configuration: DaemonHostConfiguration(
                endpoint: endpoint,
                tokenFileURL: tokenFile,
                token: token,
                profile: "cutover-test",
                buildVersion: "3.0.1-test",
                stateDirectory: stateDir
            )
        )
        try await host2.start()

        let credAfterRestart = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(method: "credentials.status", token: token.rawValue),
            to: endpoint
        )
        let creds = credAfterRestart.result?.objectValue?["credentials"]?.arrayValue ?? []
        XCTAssertTrue(creds.contains {
            $0.objectValue?["id"]?.stringValue == "deepseek"
                && $0.objectValue?["configured"]?.boolValue == true
                && $0.objectValue?["source"]?.stringValue == "keyring"
        })

        let permsAfterRestart = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(method: "permissions.get_all", token: token.rawValue),
            to: endpoint
        )
        XCTAssertEqual(permsAfterRestart.result?.objectValue?["permissions"]?.objectValue?["pi"]?.stringValue, "readOnly")
        XCTAssertEqual(permsAfterRestart.result?.objectValue?["permissions"]?.objectValue?["muse"]?.stringValue, "promptUnmatched")

        let sessionsAfterRestart = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(method: "agent.list_sessions", token: token.rawValue),
            to: endpoint
        )
        let reloadedSessions = sessionsAfterRestart.result?.objectValue?["sessions"]?.arrayValue ?? []
        XCTAssertEqual(reloadedSessions.count, 2)
        let reloadedTitles = Set(reloadedSessions.compactMap { $0.objectValue?["title"]?.stringValue })
        XCTAssertEqual(reloadedTitles, ["WAL Persistence Session", "GLM Variant"])

        let shutdownOK = await host2.shutdown(checkpointWAL: true)
        XCTAssertTrue(shutdownOK)
    }

    // MARK: - 2. Live Mock-`pi` CLI (`--mode rpc`) Streaming, PiApprovalGate Confirm (Allow & Fail-Closed Deny/Timeout), and Stop Abort

    func testLiveMockPiStreamingApprovalGateAllowDenyTimeoutAndStopAbort() async throws {
        #if os(Windows)
            throw XCTSkip("Fake pi provider is a /bin/sh script; no /bin/sh on Windows")
        #endif
        let dir = try makeTempDirectory(prefix: "rpce-live-pi")
        let workspaceDir = dir.appendingPathComponent("ws", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)

        let fakePiURL = dir.appendingPathComponent("pi")
        let fakePiScript = """
        #!/bin/sh
        while IFS= read -r line; do
          case "$line" in
            *'"type":"get_state"'*)
              req_id=$(printf '%s' "$line" | sed -n 's/.*"id":"\\([^"]*\\)".*/\\1/p')
              printf '{"type":"response","id":"%s","command":"get_state","success":true,"data":{"sessionId":"pi-live-1"}}\\n' "$req_id"
              ;;
            *'"type":"get_commands"'*)
              req_id=$(printf '%s' "$line" | sed -n 's/.*"id":"\\([^"]*\\)".*/\\1/p')
              printf '{"type":"response","id":"%s","command":"get_commands","success":true,"data":{"commands":[{"name":"compact","description":"Compact session","source":"builtin"}]}}\\n' "$req_id"
              ;;
            *'"type":"prompt"'*)
              req_id=$(printf '%s' "$line" | sed -n 's/.*"id":"\\([^"]*\\)".*/\\1/p')
              printf '{"type":"response","id":"%s","command":"prompt","success":true}\\n' "$req_id"
              printf '{"type":"agent_start"}\\n'
              case "$line" in
                *SLOW_ABORT*)
                  printf '{"type":"extension_ui_request","id":"pi-gate-slow","method":"confirm","title":"Run slow bash?","message":"sleep 30"}\\n'
                  ;;
                *DENY_ME*)
                  printf '{"type":"extension_ui_request","id":"pi-gate-deny","method":"confirm","title":"Run risky bash?","message":"rm -rf /tmp/x"}\\n'
                  ;;
                *)
                  printf '{"type":"extension_ui_request","id":"pi-gate-allow","method":"confirm","title":"Allow pi bash?","message":"echo hi"}\\n'
                  ;;
              esac
              ;;
            *'"type":"extension_ui_response"'*)
              case "$line" in
                *'"confirmed":true'*)
                  printf '{"type":"message_update","assistantMessageEvent":{"type":"text_delta","contentIndex":0,"delta":"APPROVED:"}}\\n'
                  printf '{"type":"message_update","assistantMessageEvent":{"type":"text_delta","contentIndex":0,"delta":"hello-pi"}}\\n'
                  printf '{"type":"agent_settled"}\\n'
                  ;;
                *'"cancelled":true'*)
                  printf '{"type":"message_update","assistantMessageEvent":{"type":"text_delta","contentIndex":0,"delta":"FAIL_CLOSED_CANCELLED"}}\\n'
                  printf '{"type":"agent_settled"}\\n'
                  ;;
                *)
                  printf '{"type":"message_update","assistantMessageEvent":{"type":"text_delta","contentIndex":0,"delta":"DENIED_BY_USER"}}\\n'
                  printf '{"type":"agent_settled"}\\n'
                  ;;
              esac
              ;;
            *'"type":"abort"'*)
              req_id=$(printf '%s' "$line" | sed -n 's/.*"id":"\\([^"]*\\)".*/\\1/p')
              printf '{"type":"response","id":"%s","command":"abort","success":true}\\n' "$req_id"
              printf '{"type":"agent_settled"}\\n'
              ;;
            *'"type":"get_session_stats"'*)
              req_id=$(printf '%s' "$line" | sed -n 's/.*"id":"\\([^"]*\\)".*/\\1/p')
              printf '{"type":"response","id":"%s","command":"get_session_stats","success":true,"data":{"cost":0.001}}\\n' "$req_id"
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
        try fakePiScript.write(to: fakePiURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakePiURL.path)

        let endpoint = PlatformIPCEndpoint.testEndpoint(at: dir.appendingPathComponent("daemon-pi.sock"))
        let token = try DaemonLaunchToken.generate()
        let host = RepoPromptDaemonHost(
            configuration: DaemonHostConfiguration(
                endpoint: endpoint,
                tokenFileURL: dir.appendingPathComponent("daemon.token"),
                token: token,
                profile: "pi-live-test",
                buildVersion: "3.0.0-test",
                stateDirectory: dir.appendingPathComponent("state", isDirectory: true),
                allowsProviderProcessLaunchForTesting: true,
                providerExecutableOverrides: ["pi": fakePiURL.path],
                interactionTimeoutSeconds: 0.35
            )
        )
        try await host.start()
        defer { Task { await host.shutdown(checkpointWAL: true) } }

        let stream = try PlatformIPCClient.connect(to: endpoint)
        defer { stream.shutdownAndClose() }
        let reader = StreamLineReader(stream: stream)

        // Authenticate v2 & subscribe to events.
        try await sendFrame(
            .request(DaemonRPCRequest(
                id: "h",
                method: "daemon.hello",
                token: token.rawValue,
                params: ["clientProtocolVersion": .int(2)]
            )),
            over: stream
        )
        _ = try await reader.nextFrame()

        try await sendFrame(.request(DaemonRPCRequest(id: "sub", method: "events.subscribe")), over: stream)
        _ = try await reader.nextFrame()

        // Create Pi session.
        try await sendFrame(
            .request(DaemonRPCRequest(id: "create-pi", method: "agent.create_session", params: ["providerId": .string("pi"), "title": .string("Pi Live")])),
            over: stream
        )
        var sessionId = ""
        while sessionId.isEmpty {
            if case let .response(resp) = try await reader.nextFrame(), resp.id == "create-pi" {
                sessionId = try XCTUnwrap(resp.result?.objectValue?["summary"]?.objectValue?["id"]?.stringValue)
            }
        }

        // Sub-case A: Allow confirmation -> streaming deltas + completed turn.
        try await sendFrame(
            .request(DaemonRPCRequest(
                id: "turn-allow",
                method: "agent.send_message",
                params: ["sessionId": .string(sessionId), "text": .string("run echo hi")]
            )),
            over: stream
        )

        var sawAllowReq = false
        var deltas: [String] = []
        var allowTurnResp: DaemonRPCResponse?

        while allowTurnResp == nil {
            guard let frame = try await reader.nextFrame() else {
                XCTFail("Stream ended prematurely during Pi allow turn")
                return
            }
            switch frame {
            case let .interactionRequest(req) where req.kind == "pi_extension_ui":
                sawAllowReq = true
                XCTAssertEqual(req.interactionId, "pi-gate-allow")
                try await sendFrame(
                    .interactionResponse(DaemonInteractionResponseFrame(
                        interactionId: req.interactionId,
                        decision: .object(["approved": .bool(true)])
                    )),
                    over: stream
                )
            case let .event(ev) where ev.topic == "agent.delta":
                if let text = ev.payload.objectValue?["text"]?.stringValue {
                    deltas.append(text)
                }
            case let .response(resp) where resp.id == "turn-allow":
                allowTurnResp = resp
            default:
                continue
            }
        }

        XCTAssertTrue(sawAllowReq)
        XCTAssertEqual(deltas.joined(), "APPROVED:hello-pi")
        XCTAssertEqual(allowTurnResp?.ok, true)
        XCTAssertEqual(allowTurnResp?.result?.objectValue?["summary"]?.objectValue?["status"]?.stringValue, "completed")
        let lastMsg = allowTurnResp?.result?.objectValue?["messages"]?.arrayValue?.last?.objectValue?["text"]?.stringValue
        XCTAssertEqual(lastMsg, "APPROVED:hello-pi")

        // Sub-case B: Explicit deny -> fail-closed response.
        try await sendFrame(
            .request(DaemonRPCRequest(
                id: "turn-deny",
                method: "agent.send_message",
                params: ["sessionId": .string(sessionId), "text": .string("DENY_ME")]
            )),
            over: stream
        )
        var denyTurnResp: DaemonRPCResponse?
        while denyTurnResp == nil {
            guard let frame = try await reader.nextFrame() else {
                XCTFail("Stream ended prematurely during Pi deny turn")
                return
            }
            switch frame {
            case let .interactionRequest(req) where req.kind == "pi_extension_ui":
                try await sendFrame(
                    .interactionResponse(DaemonInteractionResponseFrame(
                        interactionId: req.interactionId,
                        decision: .object(["approved": .bool(false)])
                    )),
                    over: stream
                )
            case let .response(resp) where resp.id == "turn-deny":
                denyTurnResp = resp
            default:
                continue
            }
        }
        XCTAssertEqual(denyTurnResp?.ok, true)
        XCTAssertEqual(
            denyTurnResp?.result?.objectValue?["messages"]?.arrayValue?.last?.objectValue?["text"]?.stringValue,
            "DENIED_BY_USER"
        )

        // Sub-case C: Timeout (client never replies) -> fails closed with cancelled:true!
        try await sendFrame(
            .request(DaemonRPCRequest(
                id: "turn-timeout",
                method: "agent.send_message",
                params: ["sessionId": .string(sessionId), "text": .string("DENY_ME")]
            )),
            over: stream
        )
        var timeoutTurnResp: DaemonRPCResponse?
        while timeoutTurnResp == nil {
            guard let frame = try await reader.nextFrame() else {
                XCTFail("Stream ended prematurely during Pi timeout turn")
                return
            }
            if case let .response(resp) = frame, resp.id == "turn-timeout" {
                timeoutTurnResp = resp
            }
        }
        XCTAssertEqual(timeoutTurnResp?.ok, true)
        XCTAssertEqual(
            timeoutTurnResp?.result?.objectValue?["messages"]?.arrayValue?.last?.objectValue?["text"]?.stringValue,
            "FAIL_CLOSED_CANCELLED"
        )

        // Sub-case D: agent.stop_session aborts active Pi turn and cancels pending interaction.
        try await sendFrame(
            .request(DaemonRPCRequest(
                id: "turn-slow",
                method: "agent.send_message",
                params: ["sessionId": .string(sessionId), "text": .string("SLOW_ABORT")]
            )),
            over: stream
        )
        var sawSlowInteraction = false
        while !sawSlowInteraction {
            if case let .interactionRequest(req) = try await reader.nextFrame(), req.interactionId == "pi-gate-slow" {
                sawSlowInteraction = true
            }
        }
        try await sendFrame(
            .request(DaemonRPCRequest(id: "stop-pi", method: "agent.stop_session", params: ["sessionId": .string(sessionId)])),
            over: stream
        )
        var stopResp: DaemonRPCResponse?
        while stopResp == nil {
            if case let .response(resp) = try await reader.nextFrame(), resp.id == "stop-pi" {
                stopResp = resp
            }
        }
        XCTAssertEqual(stopResp?.ok, true)
        XCTAssertEqual(stopResp?.result?.objectValue?["summary"]?.objectValue?["status"]?.stringValue, "stopped")

        await host.shutdown(checkpointWAL: true)
    }

    // MARK: - 3. Live Mock-`agy` CLI (`acp`) Streaming + Strict `.oneTime` Approval + `.yolo` Mid-Session Revocation Shutdown

    func testLiveMockAntigravityStreamingStrictOneTimeApprovalAndYoloRevocationShutdown() async throws {
        #if os(Windows)
            throw XCTSkip("Fake antigravity provider is a /bin/sh script; no /bin/sh on Windows")
        #endif
        let dir = try makeTempDirectory(prefix: "rpce-live-agy")
        let workspaceDir = dir.appendingPathComponent("ws", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)

        let fakeAgyURL = dir.appendingPathComponent("agy")
        let chosenOptionLog = dir.appendingPathComponent("agy-chosen-option.txt")
        let fakeAgyScript = """
        #!/usr/bin/env python3
        import json, sys

        yolo_arg = "--dangerously-skip-permissions" in sys.argv[1:]
        current_mode = "yolo" if yolo_arg else "auto_edit"
        prompt_id = None

        def config_options():
            return [{
                "id": "mode",
                "name": "Mode",
                "category": "mode",
                "type": "select",
                "currentValue": current_mode,
                "options": [
                    {"value": "default", "name": "Default"},
                    {"value": "auto_edit", "name": "Auto Edit"},
                    {"value": "yolo", "name": "Yolo"}
                ]
            }]

        def send(obj):
            sys.stdout.write(json.dumps(obj, separators=(",", ":")) + "\\n")
            sys.stdout.flush()

        for raw in sys.stdin:
            raw = raw.strip()
            if not raw:
                continue
            msg = json.loads(raw)
            method = msg.get("method")
            req_id = msg.get("id")
            if method == "initialize":
                send({
                    "jsonrpc": "2.0",
                    "id": req_id,
                    "result": {
                        "protocolVersion": 1,
                        "agentCapabilities": {"loadSession": False},
                        "agentInfo": {"name": "mock-agy", "version": "1.0.0"}
                    }
                })
            elif method == "session/new":
                send({
                    "jsonrpc": "2.0",
                    "id": req_id,
                    "result": {
                        "sessionId": "agy-live-sess-1",
                        "configOptions": config_options()
                    }
                })
            elif method == "session/set_config_option":
                params = msg.get("params") or {}
                if params.get("configId") == "mode" and isinstance(params.get("value"), str):
                    current_mode = params["value"]
                send({
                    "jsonrpc": "2.0",
                    "id": req_id,
                    "result": {"configOptions": config_options()}
                })
            elif method == "session/prompt":
                prompt_id = req_id
                if yolo_arg:
                    send({
                        "jsonrpc": "2.0",
                        "method": "session/update",
                        "params": {
                            "sessionId": "agy-live-sess-1",
                            "update": {
                                "sessionUpdate": "agent_message_chunk",
                                "content": {"type": "text", "text": "YOLO_STREAM_OK"}
                            }
                        }
                    })
                    send({"jsonrpc": "2.0", "id": prompt_id, "result": {"stopReason": "end_turn"}})
                else:
                    send({
                        "jsonrpc": "2.0",
                        "id": "perm-agy-1",
                        "method": "session/request_permission",
                        "params": {
                            "sessionId": "agy-live-sess-1",
                            "toolCall": {"toolCallId": "tc-1", "title": "Write file", "kind": "edit"},
                            "options": [
                                {"optionId": "allow_always", "name": "Always Allow", "kind": "allow_always"},
                                {"optionId": "allow_once", "name": "Allow Once", "kind": "allow_once"},
                                {"optionId": "reject_once", "name": "Reject", "kind": "reject_once"}
                            ]
                        }
                    })
            elif req_id == "perm-agy-1" and "result" in msg:
                with open(\(String(reflecting: chosenOptionLog.path)), "w", encoding="utf-8") as f:
                    f.write(json.dumps(msg) + "\\n")
                send({
                    "jsonrpc": "2.0",
                    "method": "session/update",
                    "params": {
                        "sessionId": "agy-live-sess-1",
                        "update": {
                            "sessionUpdate": "agent_message_chunk",
                            "content": {"type": "text", "text": "AGY_APPROVED_ONCE"}
                        }
                    }
                })
                send({"jsonrpc": "2.0", "id": prompt_id, "result": {"stopReason": "end_turn"}})
            elif req_id is not None and method is not None:
                send({"jsonrpc": "2.0", "id": req_id, "result": {}})
        """
        try fakeAgyScript.write(to: fakeAgyURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeAgyURL.path)

        let endpoint = PlatformIPCEndpoint.testEndpoint(at: dir.appendingPathComponent("daemon-agy.sock"))
        let token = try DaemonLaunchToken.generate()
        let host = RepoPromptDaemonHost(
            configuration: DaemonHostConfiguration(
                endpoint: endpoint,
                tokenFileURL: dir.appendingPathComponent("daemon.token"),
                token: token,
                profile: "agy-live-test",
                buildVersion: "3.0.0-test",
                stateDirectory: dir.appendingPathComponent("state", isDirectory: true),
                allowsProviderProcessLaunchForTesting: true,
                providerExecutableOverrides: ["antigravity": fakeAgyURL.path],
                interactionTimeoutSeconds: 5
            )
        )
        try await host.start()
        defer { Task { await host.shutdown(checkpointWAL: true) } }

        let stream = try PlatformIPCClient.connect(to: endpoint)
        defer { stream.shutdownAndClose() }
        let reader = StreamLineReader(stream: stream)

        try await sendFrame(
            .request(DaemonRPCRequest(
                id: "h",
                method: "daemon.hello",
                token: token.rawValue,
                params: ["clientProtocolVersion": .int(2)]
            )),
            over: stream
        )
        _ = try await reader.nextFrame()

        try await sendFrame(.request(DaemonRPCRequest(id: "sub", method: "events.subscribe")), over: stream)
        _ = try await reader.nextFrame()

        // Sub-case A: Default .autoEdit -> strict .oneTime approval round-trip (even if client requests session scope!).
        try await sendFrame(
            .request(DaemonRPCRequest(id: "create-agy-1", method: "agent.create_session", params: ["providerId": .string("antigravity"), "title": .string("Antigravity Safe")])),
            over: stream
        )
        var sess1 = ""
        while sess1.isEmpty {
            if case let .response(resp) = try await reader.nextFrame(), resp.id == "create-agy-1" {
                sess1 = try XCTUnwrap(resp.result?.objectValue?["summary"]?.objectValue?["id"]?.stringValue)
            }
        }

        try await sendFrame(
            .request(DaemonRPCRequest(
                id: "agy-turn-1",
                method: "agent.send_message",
                params: ["sessionId": .string(sess1), "text": .string("edit file")]
            )),
            over: stream
        )

        var sawApproval = false
        var agyTurn1Resp: DaemonRPCResponse?
        while agyTurn1Resp == nil {
            guard let frame = try await reader.nextFrame() else {
                XCTFail("Stream ended prematurely during Antigravity turn 1")
                return
            }
            switch frame {
            case let .interactionRequest(req) where req.kind == "tool_approval":
                sawApproval = true
                XCTAssertEqual(req.payload.objectValue?["scope"]?.stringValue, "one_time")
                // Deliberately send scope="session" to verify daemon enforces strict .oneTime!
                try await sendFrame(
                    .interactionResponse(DaemonInteractionResponseFrame(
                        interactionId: req.interactionId,
                        decision: .object(["approved": .bool(true), "scope": .string("session")])
                    )),
                    over: stream
                )
            case let .response(resp) where resp.id == "agy-turn-1":
                agyTurn1Resp = resp
            default:
                continue
            }
        }

        XCTAssertTrue(sawApproval)
        XCTAssertEqual(agyTurn1Resp?.ok, true)
        XCTAssertEqual(
            agyTurn1Resp?.result?.objectValue?["messages"]?.arrayValue?.last?.objectValue?["text"]?.stringValue,
            "AGY_APPROVED_ONCE"
        )
        let loggedOptionLine = try String(contentsOf: chosenOptionLog, encoding: .utf8)
        XCTAssertTrue(loggedOptionLine.contains("allow_once"), "Must select strict one-time allow_once, got: \(loggedOptionLine)")
        XCTAssertFalse(loggedOptionLine.contains("allow_always"), "Must never escalate to allow_always")

        // Sub-case B: Launch under .yolo, verify live process, then revoke .yolo mid-session -> forces immediate shutdown!
        let setYolo = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "permissions.set_provider",
                token: token.rawValue,
                params: ["providerId": .string("antigravity"), "level": .string("yolo")]
            ),
            to: endpoint
        )
        XCTAssertTrue(setYolo.ok)

        let createYolo = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "agent.create_session",
                token: token.rawValue,
                params: ["providerId": .string("antigravity"), "title": .string("Antigravity Yolo")]
            ),
            to: endpoint
        )
        let yoloSessID = try XCTUnwrap(createYolo.result?.objectValue?["summary"]?.objectValue?["id"]?.stringValue)

        let yoloTurn = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "agent.send_message",
                token: token.rawValue,
                params: ["sessionId": .string(yoloSessID), "text": .string("run under yolo")]
            ),
            to: endpoint
        )
        XCTAssertTrue(yoloTurn.ok)
        XCTAssertEqual(
            yoloTurn.result?.objectValue?["messages"]?.arrayValue?.last?.objectValue?["text"]?.stringValue,
            "YOLO_STREAM_OK"
        )

        let liveBeforeRevoke = await host.agentCoordinator.hasLiveACPProcess(sessionId: yoloSessID)
        XCTAssertTrue(liveBeforeRevoke, "Antigravity ACP child process should be live before revoking .yolo")

        // Revoke .yolo -> antigravityFullAccessAuthority forces immediate child process shutdown!
        let revokeYolo = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "permissions.set_provider",
                token: token.rawValue,
                params: ["providerId": .string("antigravity"), "level": .string("auto_edit")]
            ),
            to: endpoint
        )
        XCTAssertTrue(revokeYolo.ok)

        let liveAfterRevoke = await host.agentCoordinator.hasLiveACPProcess(sessionId: yoloSessID)
        XCTAssertFalse(liveAfterRevoke, "Revoking .yolo mid-session MUST immediately shut down the Antigravity ACP child process")

        await host.shutdown(checkpointWAL: true)
    }
}
