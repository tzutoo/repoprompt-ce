import Foundation
import RepoPromptDaemonCore
import RepoPromptPlatform
import XCTest

final class RepoPromptDaemonCoreTests: XCTestCase {
    private func makeTempDirectory() throws -> URL {
        let dir = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("rpce-daemon-test-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }
        return dir
    }

    func testPlatformIPCConcurrentClientsAndExclusivity() async throws {
        let dir = try makeTempDirectory()
        let endpoint = PlatformIPCEndpoint.testEndpoint(at: dir.appendingPathComponent("echo.sock"))
        let server = NativePlatformIPCServer(endpoint: endpoint)
        let observedPeerPIDs = PlatformLockedState<[Int32]>(initialState: [])

        try server.start { stream in
            // The duplicate-bind exclusivity probe below connects and closes
            // without sending; only record peers that actually speak.
            var recordedPeer = false
            while let chunk = try? await stream.readChunk(maxBytes: 4096), !chunk.isEmpty {
                if !recordedPeer, let pid = stream.peerCredentials.pid {
                    recordedPeer = true
                    observedPeerPIDs.withLock { $0.append(pid) }
                }
                try? await stream.writeAll(chunk)
            }
            stream.shutdownAndClose()
        }
        defer { server.stopSync() }

        // A second server binding the same live endpoint must fail with addressInUse.
        let duplicate = NativePlatformIPCServer(endpoint: endpoint)
        XCTAssertThrowsError(try duplicate.start { _ in }) { error in
            guard case PlatformIPCError.addressInUse = error else {
                XCTFail("Expected addressInUse, got \(error)")
                return
            }
        }

        // Run 4 concurrent clients through the accept loop.
        try await withThrowingTaskGroup(of: String.self) { group in
            for idx in 0 ..< 4 {
                group.addTask {
                    let stream = try PlatformIPCClient.connect(to: endpoint)
                    defer { stream.shutdownAndClose() }
                    let message = "ping-\(idx)"
                    try await stream.writeAll(Data(message.utf8))
                    let reply = try await stream.readChunk(maxBytes: 64)
                    return String(decoding: reply, as: UTF8.self)
                }
            }
            var replies: Set<String> = []
            for try await reply in group {
                replies.insert(reply)
            }
            XCTAssertEqual(replies, ["ping-0", "ping-1", "ping-2", "ping-3"])
        }

        let pids = observedPeerPIDs.withLock { $0 }
        XCTAssertEqual(pids.count, 4)
        XCTAssertTrue(pids.allSatisfy { $0 == ProcessInfo.processInfo.processIdentifier })
    }

    func testPlatformKillSignalWatcherReceivesTrigger() async throws {
        #if os(Windows)
            // Named-event trigger path is unverified on Windows (stop path is
            // exercised by daemon smoke teardown); root-cause before enabling.
            throw XCTSkip("Windows named-event kill-signal delivery unverified")
        #endif
        let dir = try makeTempDirectory()
        let target = PlatformKillSignalTarget.makeDefault(directory: dir, token: UUID().uuidString)
        let watcher = PlatformKillSignalWatcher(target: target)

        let triggered = expectation(description: "kill signal delivered")
        try watcher.start(pollMilliseconds: 10) {
            triggered.fulfill()
        }
        defer { watcher.stop() }

        try PlatformKillSignalSender.trigger(target)
        await fulfillment(of: [triggered], timeout: 2.0)
    }

    func testDaemonTokenFileStoreAndConstantTimeMatch() throws {
        let dir = try makeTempDirectory()
        let token = try DaemonLaunchToken.generate()
        XCTAssertEqual(token.rawValue.count, 64)
        XCTAssertTrue(token.matches(token.rawValue))
        XCTAssertFalse(token.matches("wrong-token"))
        XCTAssertFalse(token.matches(nil))

        let tokenURL = dir.appendingPathComponent("daemon-session.token")
        let store = DaemonTokenFileStore(tokenFileURL: tokenURL, token: token)
        try store.write()
        let loaded = try DaemonTokenFileStore.read(from: tokenURL)
        XCTAssertEqual(loaded, token)

        #if !os(Windows)
            let attrs = try FileManager.default.attributesOfItem(atPath: tokenURL.path)
            let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
            XCTAssertEqual(perms, 0o600)
        #endif

        store.remove()
        XCTAssertFalse(FileManager.default.fileExists(atPath: tokenURL.path))
    }

    func testDaemonUpgradePolicyDecisions() {
        func makeHello(proto: Int = 1, build: String, runs: Int) -> DaemonHelloResponse {
            DaemonHelloResponse(
                protocolVersion: proto,
                daemonBuildVersion: build,
                pid: 42,
                profile: "default",
                platform: "macos",
                activeRunCount: runs,
                capabilities: [],
                providers: []
            )
        }

        XCTAssertEqual(
            DaemonUpgradePolicy.evaluate(hello: makeHello(build: "1.2.0", runs: 2), expectedBuildVersion: "1.2.0"),
            .compatibleReuse
        )
        XCTAssertEqual(
            DaemonUpgradePolicy.evaluate(hello: makeHello(build: "1.1.0", runs: 0), expectedBuildVersion: "1.2.0"),
            .restartForUpgrade
        )
        XCTAssertEqual(
            DaemonUpgradePolicy.evaluate(hello: makeHello(build: "1.1.0", runs: 3), expectedBuildVersion: "1.2.0"),
            .deferUpgradeActiveRuns(activeRunCount: 3)
        )
        XCTAssertEqual(
            DaemonUpgradePolicy.evaluate(hello: makeHello(proto: 99, build: "1.2.0", runs: 0), expectedBuildVersion: "1.2.0"),
            .incompatibleProtocol(clientVersion: DaemonProtocolConstants.protocolVersion, daemonVersion: 99)
        )
    }

    func testDaemonHostAuthWorkspaceAndUpgradeHandoff() async throws {
        let dir = try makeTempDirectory()
        let workspaceDir = dir.appendingPathComponent("project", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
        let sampleFile = workspaceDir.appendingPathComponent("hello.txt")
        try "hello cross-platform daemon".write(to: sampleFile, atomically: true, encoding: .utf8)

        let outsideFile = dir.appendingPathComponent("secret.txt")
        try "outside".write(to: outsideFile, atomically: true, encoding: .utf8)

        let endpoint = PlatformIPCEndpoint.testEndpoint(at: dir.appendingPathComponent("daemon.sock"))
        let tokenFile = dir.appendingPathComponent("daemon.token")
        let token = try DaemonLaunchToken.generate()
        let walCheckpointed = PlatformLockedState(initialState: false)

        let config = DaemonHostConfiguration(
            endpoint: endpoint,
            tokenFileURL: tokenFile,
            token: token,
            profile: "test-profile",
            buildVersion: "2.0.0-test",
            walCheckpointHandler: {
                walCheckpointed.withLock { $0 = true }
                return true
            }
        )
        let host = RepoPromptDaemonHost(configuration: config)
        try await host.start()

        // 1. Unauthorized client is rejected.
        let unauth = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(method: "daemon.hello", token: "bad-token"),
            to: endpoint
        )
        XCTAssertFalse(unauth.ok)
        XCTAssertEqual(unauth.error?.code, "unauthorized")

        // 2. Authorized daemon.hello returns full metadata + provider catalog.
        let hello = try await RepoPromptDaemonClient.hello(endpoint: endpoint, token: token)
        XCTAssertEqual(hello.protocolVersion, DaemonProtocolConstants.protocolVersion)
        XCTAssertEqual(hello.daemonBuildVersion, "2.0.0-test")
        XCTAssertEqual(hello.profile, "test-profile")
        XCTAssertEqual(hello.activeRunCount, 0)
        XCTAssertTrue(hello.providers.contains { $0.id == "codex" })
        XCTAssertTrue(hello.providers.contains { $0.id == "claude" })

        // 3. Workspace open, read inside root succeeds, read outside root denied, selection & prompt round-trip.
        let openResp = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "workspace.open",
                token: token.rawValue,
                params: ["path": .string(workspaceDir.path)]
            ),
            to: endpoint
        )
        XCTAssertTrue(openResp.ok)

        let readOK = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "workspace.read_file",
                token: token.rawValue,
                params: ["path": .string(sampleFile.path)]
            ),
            to: endpoint
        )
        XCTAssertTrue(readOK.ok)
        XCTAssertEqual(readOK.result?.objectValue?["content"]?.stringValue, "hello cross-platform daemon")

        let readDenied = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "workspace.read_file",
                token: token.rawValue,
                params: ["path": .string(outsideFile.path)]
            ),
            to: endpoint
        )
        XCTAssertFalse(readDenied.ok)
        XCTAssertEqual(readDenied.error?.code, "access_denied")

        let setSel = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "selection.set",
                token: token.rawValue,
                params: ["paths": .array([.string("hello.txt")])]
            ),
            to: endpoint
        )
        XCTAssertTrue(setSel.ok)

        let setPrompt = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "prompt.set",
                token: token.rawValue,
                params: ["text": .string("Review hello.txt")]
            ),
            to: endpoint
        )
        XCTAssertTrue(setPrompt.ok)

        let getPrompt = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(method: "prompt.get", token: token.rawValue),
            to: endpoint
        )
        XCTAssertEqual(getPrompt.result?.objectValue?["text"]?.stringValue, "Review hello.txt")

        // 3b. Context Workbench RPCs: workspace.tree, workspace.search, prompt.export, vcs.status.
        let treeResp = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(method: "workspace.tree", token: token.rawValue),
            to: endpoint
        )
        XCTAssertTrue(treeResp.ok)
        let treeEntries = treeResp.result?.objectValue?["entries"]?.arrayValue ?? []
        XCTAssertTrue(treeEntries.contains { $0.objectValue?["relativePath"]?.stringValue == "hello.txt" })

        let searchResp = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "workspace.search",
                token: token.rawValue,
                params: ["query": .string("cross-platform"), "mode": .string("content")]
            ),
            to: endpoint
        )
        XCTAssertTrue(searchResp.ok)
        let matches = searchResp.result?.objectValue?["matches"]?.arrayValue ?? []
        XCTAssertEqual(matches.count, 1)
        XCTAssertEqual(matches.first?.objectValue?["relativePath"]?.stringValue, "hello.txt")

        let exportResp = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "prompt.export",
                token: token.rawValue,
                params: ["format": .string("xml")]
            ),
            to: endpoint
        )
        XCTAssertTrue(exportResp.ok)
        let exportedText = exportResp.result?.objectValue?["renderedText"]?.stringValue ?? ""
        XCTAssertTrue(exportedText.contains("<user_instructions>\nReview hello.txt\n</user_instructions>"))
        XCTAssertTrue(exportedText.contains("<file path=\"hello.txt\">"))

        let vcsResp = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(method: "vcs.status", token: token.rawValue),
            to: endpoint
        )
        XCTAssertTrue(vcsResp.ok)
        XCTAssertEqual(vcsResp.result?.objectValue?["isGitRepo"]?.boolValue, false)

        // 3c. Waves 2-3 RPCs: Agent sessions, Overseer links, Settings, and Credentials status.
        let s1 = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "agent.create_session",
                token: token.rawValue,
                params: ["providerId": .string("codex"), "title": .string("Lead")]
            ),
            to: endpoint
        )
        let s2 = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "agent.create_session",
                token: token.rawValue,
                params: ["providerId": .string("claude"), "title": .string("Worker")]
            ),
            to: endpoint
        )
        let s1ID = try XCTUnwrap(s1.result?.objectValue?["summary"]?.objectValue?["id"]?.stringValue)
        let s2ID = try XCTUnwrap(s2.result?.objectValue?["summary"]?.objectValue?["id"]?.stringValue)

        let msgResp = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "agent.send_message",
                token: token.rawValue,
                params: ["sessionId": .string(s1ID), "text": .string("Analyze workspace")]
            ),
            to: endpoint
        )
        XCTAssertTrue(msgResp.ok)
        XCTAssertEqual(msgResp.result?.objectValue?["messages"]?.arrayValue?.count, 2)

        let linkResp = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "overseer.create_link",
                token: token.rawValue,
                params: ["overseerSessionId": .string(s1ID), "targetSessionId": .string(s2ID)]
            ),
            to: endpoint
        )
        XCTAssertTrue(linkResp.ok)
        let linkID = try XCTUnwrap(linkResp.result?.objectValue?["id"]?.stringValue)

        let revokeResp = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "overseer.revoke_link",
                token: token.rawValue,
                params: ["linkId": .string(linkID)]
            ),
            to: endpoint
        )
        XCTAssertTrue(revokeResp.ok)
        XCTAssertEqual(revokeResp.result?.objectValue?["active"]?.boolValue, false)

        let settingsResp = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "settings.update",
                token: token.rawValue,
                params: ["defaultExportFormat": .string("markdown"), "backgroundDaemonMode": .bool(true)]
            ),
            to: endpoint
        )
        XCTAssertTrue(settingsResp.ok)
        XCTAssertEqual(settingsResp.result?.objectValue?["defaultExportFormat"]?.stringValue, "markdown")
        XCTAssertEqual(settingsResp.result?.objectValue?["backgroundDaemonMode"]?.boolValue, true)

        let credSet = try await RepoPromptDaemonClient.send(
            DaemonRPCRequest(
                method: "credentials.set",
                token: token.rawValue,
                params: ["id": .string("openai"), "value": .string("test-ephemeral-value")]
            ),
            to: endpoint
        )
        XCTAssertTrue(credSet.ok)
        let credList = credSet.result?.objectValue?["credentials"]?.arrayValue ?? []
        XCTAssertTrue(credList.contains {
            $0.objectValue?["id"]?.stringValue == "openai" && $0.objectValue?["configured"]?.boolValue == true
        })

        // 4. Upgrade handoff refused while an active run is registered.
        await host.registerActiveRun(id: "run-1")
        let blockedRestart = try await RepoPromptDaemonClient.requestRestartForUpgrade(
            endpoint: endpoint,
            token: token
        )
        XCTAssertFalse(blockedRestart.accepted)
        XCTAssertEqual(blockedRestart.reason, "active_runs_in_progress")
        XCTAssertEqual(blockedRestart.activeRunCount, 1)

        // 5. Once active runs finish, restart_for_upgrade checkpoints WAL and stops daemon cleanly.
        await host.finishActiveRun(id: "run-1")
        let acceptedRestart = try await RepoPromptDaemonClient.requestRestartForUpgrade(
            endpoint: endpoint,
            token: token
        )
        XCTAssertTrue(acceptedRestart.accepted)
        XCTAssertTrue(acceptedRestart.walCheckpointed)

        await host.waitUntilStopped()
        XCTAssertTrue(walCheckpointed.withLock { $0 })
        XCTAssertFalse(FileManager.default.fileExists(atPath: tokenFile.path))
    }
}
