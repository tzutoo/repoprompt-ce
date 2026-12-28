import Foundation
@testable import RepoPromptDaemonCore
import RepoPromptPlatform
import XCTest

final class DaemonProtocolV2AndEventHubTests: XCTestCase {
    private func makeTempDirectory() throws -> URL {
        let dir = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("rpce-v2-test-\(UUID().uuidString.prefix(8))", isDirectory: true)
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

    private func sendRawLine(_ json: String, over stream: any PlatformIPCStream) async throws {
        try await stream.writeAll(Data((json + "\n").utf8))
    }

    private actor StreamLineReader {
        private let stream: any PlatformIPCStream
        private var buffer = Data()

        init(stream: any PlatformIPCStream) {
            self.stream = stream
        }

        func nextLine() async throws -> Data? {
            let newline: UInt8 = 0x0A
            while true {
                if let idx = buffer.firstIndex(of: newline) {
                    let line = Data(buffer[..<idx])
                    buffer.removeSubrange(...idx)
                    return line
                }
                let chunk = try await stream.readChunk(maxBytes: 65536)
                if chunk.isEmpty {
                    return nil
                }
                buffer.append(chunk)
            }
        }

        func nextFrame() async throws -> DaemonWireFrame? {
            guard let line = try await nextLine() else { return nil }
            return try JSONDecoder().decode(DaemonWireFrame.self, from: line)
        }
    }

    private actor AsyncBarrier {
        private let target: Int
        private var arrived = 0
        private var targetWaiters: [CheckedContinuation<Void, Never>] = []
        private var releaseWaiters: [CheckedContinuation<Void, Never>] = []
        private var released = false

        init(target: Int) {
            self.target = target
        }

        func arriveAndWait() async {
            arrived += 1
            if arrived >= target {
                let waiters = targetWaiters
                targetWaiters.removeAll()
                for waiter in waiters {
                    waiter.resume()
                }
            }
            if released { return }
            await withCheckedContinuation { continuation in
                releaseWaiters.append(continuation)
            }
        }

        func waitUntilAllArrived() async {
            if arrived >= target { return }
            await withCheckedContinuation { continuation in
                targetWaiters.append(continuation)
            }
        }

        func releaseAll() {
            released = true
            let waiters = releaseWaiters
            releaseWaiters.removeAll()
            for waiter in waiters {
                waiter.resume()
            }
        }
    }

    // MARK: - 1. Flat "type" Wire Coding & v1 Compatibility

    func testDaemonWireFrameFlatJSONCodingAndV1Compatibility() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let decoder = JSONDecoder()

        let request = DaemonRPCRequest(
            id: "req-1",
            method: "daemon.ping",
            token: "tok",
            params: ["k": .string("v")]
        )
        let response = DaemonRPCResponse.success(id: "req-1", result: .object(["pong": .bool(true)]))
        let event = DaemonEventFrame(
            seq: 42,
            topic: "agent.delta",
            sessionId: "sess-1",
            workspaceId: "ws-1",
            timestampISO8601: "2026-12-07T00:00:00Z",
            payload: .object(["text": .string("hello")])
        )
        let interactionReq = DaemonInteractionRequestFrame(
            interactionId: "int-1",
            seq: 43,
            kind: "pi_extension_ui",
            sessionId: "sess-1",
            timeoutSeconds: 30,
            payload: .object(["command": .string("rm -rf /tmp/foo")])
        )
        let interactionResp = DaemonInteractionResponseFrame(
            interactionId: "int-1",
            decision: .object(["approved": .bool(true)])
        )

        let frames: [(DaemonWireFrame, String)] = [
            (.request(request), "request"),
            (.response(response), "response"),
            (.event(event), "event"),
            (.interactionRequest(interactionReq), "interaction_request"),
            (.interactionResponse(interactionResp), "interaction_response")
        ]

        for (frame, expectedType) in frames {
            let encoded = try encoder.encode(frame)
            let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            XCTAssertEqual(obj["type"] as? String, expectedType)
            // Must be strictly flat — no Swift synthesized wrapper keys.
            XCTAssertNil(obj["_0"])
            XCTAssertNil(obj["request"])
            XCTAssertNil(obj["response"])
            let decoded = try decoder.decode(DaemonWireFrame.self, from: encoded)
            XCTAssertEqual(decoded, frame)
        }

        // Stateless v1 JSON omitting "type" must default to `.request`.
        let v1JSON = #"{"id":"v1-ping","method":"daemon.ping","token":"secret"}"#
        let decodedV1 = try decoder.decode(DaemonWireFrame.self, from: Data(v1JSON.utf8))
        XCTAssertEqual(
            decodedV1,
            .request(DaemonRPCRequest(id: "v1-ping", method: "daemon.ping", token: "secret", params: nil))
        )

        // Flat v2 response still decodes as a plain DaemonRPCResponse for v1 clients.
        let flatResponseData = try encoder.encode(DaemonWireFrame.response(response))
        let plainResp = try decoder.decode(DaemonRPCResponse.self, from: flatResponseData)
        XCTAssertEqual(plainResp, response)
    }

    // MARK: - 2. Protocol v1/v2 Negotiation & Auth Enforcement

    func testProtocolV1AndV2NegotiationAndAuthEnforcement() async throws {
        let dir = try makeTempDirectory()
        let endpoint = PlatformIPCEndpoint.testEndpoint(at: dir.appendingPathComponent("daemon.sock"))
        let token = try DaemonLaunchToken.generate()
        let host = RepoPromptDaemonHost(
            configuration: DaemonHostConfiguration(
                endpoint: endpoint,
                tokenFileURL: dir.appendingPathComponent("daemon.token"),
                token: token,
                buildVersion: "2.0.0-test"
            )
        )
        try await host.start()
        defer { Task { await host.shutdown(checkpointWAL: false) } }

        // A. Stateless v1 client (no "type", no clientProtocolVersion) negotiates protocolVersion = 1.
        let v1Stream = try PlatformIPCClient.connect(to: endpoint)
        defer { v1Stream.shutdownAndClose() }
        let v1Reader = StreamLineReader(stream: v1Stream)
        try await sendRawLine(
            #"{"id":"h1","method":"daemon.hello","token":"\#(token.rawValue)"}"#,
            over: v1Stream
        )
        let v1Frame = try await v1Reader.nextFrame()
        guard case let .response(v1Resp) = v1Frame else {
            XCTFail("Expected response frame, got \(String(describing: v1Frame))")
            return
        }
        XCTAssertTrue(v1Resp.ok)
        let v1Hello = try XCTUnwrap(v1Resp.result).decode(DaemonHelloResponse.self)
        XCTAssertEqual(v1Hello.protocolVersion, 1)

        // B. Invalid daemon.hello token rejects and closes connection.
        let badStream = try PlatformIPCClient.connect(to: endpoint)
        defer { badStream.shutdownAndClose() }
        let badReader = StreamLineReader(stream: badStream)
        try await sendFrame(
            .request(DaemonRPCRequest(id: "bad-h", method: "daemon.hello", token: "wrong-token")),
            over: badStream
        )
        let badFrame = try await badReader.nextFrame()
        guard case let .response(badResp) = badFrame else {
            XCTFail("Expected unauthorized response")
            return
        }
        XCTAssertFalse(badResp.ok)
        XCTAssertEqual(badResp.error?.code, "unauthorized")
        // Connection should now close (EOF or closed error).
        let afterBad = try? await badReader.nextLine()
        XCTAssertNil(afterBad)

        // C. Unauthenticated connection: events.subscribe, interaction_response, and tokenless RPCs all fail closed.
        let unauthStream = try PlatformIPCClient.connect(to: endpoint)
        defer { unauthStream.shutdownAndClose() }
        let unauthReader = StreamLineReader(stream: unauthStream)

        try await sendFrame(
            .request(DaemonRPCRequest(id: "sub-unauth", method: "events.subscribe", token: token.rawValue)),
            over: unauthStream
        )
        if case let .response(subResp) = try await unauthReader.nextFrame() {
            XCTAssertFalse(subResp.ok)
            XCTAssertEqual(subResp.error?.code, "unauthorized")
        } else {
            XCTFail("Expected unauthorized response for events.subscribe without daemon.hello")
        }

        try await sendFrame(
            .request(DaemonRPCRequest(id: "ping-notok", method: "daemon.ping", token: nil)),
            over: unauthStream
        )
        if case let .response(pingResp) = try await unauthReader.nextFrame() {
            XCTAssertFalse(pingResp.ok)
            XCTAssertEqual(pingResp.error?.code, "unauthorized")
        } else {
            XCTFail("Expected unauthorized response for tokenless request")
        }

        // Unauthenticated raw interaction_response frame fails closed and closes connection.
        try await sendFrame(
            .interactionResponse(DaemonInteractionResponseFrame(interactionId: "int-unauth", decision: .bool(true))),
            over: unauthStream
        )
        if case let .response(intResp) = try await unauthReader.nextFrame() {
            XCTAssertFalse(intResp.ok)
            XCTAssertEqual(intResp.error?.code, "unauthorized")
        } else {
            XCTFail("Expected unauthorized response for unauthenticated interaction_response")
        }
        let afterInt = try? await unauthReader.nextLine()
        XCTAssertNil(afterInt)

        // D. Authenticated v2 connection negotiates protocolVersion = 2 and accepts tokenless follow-up requests.
        let v2Stream = try PlatformIPCClient.connect(to: endpoint)
        defer { v2Stream.shutdownAndClose() }
        let v2Reader = StreamLineReader(stream: v2Stream)
        try await sendFrame(
            .request(
                DaemonRPCRequest(
                    id: "h2",
                    method: "daemon.hello",
                    token: token.rawValue,
                    params: ["clientProtocolVersion": .int(2), "clientId": .string("test-client")]
                )
            ),
            over: v2Stream
        )
        if case let .response(h2Resp) = try await v2Reader.nextFrame() {
            XCTAssertTrue(h2Resp.ok)
            let h2 = try XCTUnwrap(h2Resp.result).decode(DaemonHelloResponse.self)
            XCTAssertEqual(h2.protocolVersion, 2)
            XCTAssertNotNil(h2.daemonInstanceId)
            XCTAssertTrue(h2.capabilities.contains("events.subscribe"))
            XCTAssertTrue(h2.capabilities.contains("interaction_response"))
        } else {
            XCTFail("Expected daemon.hello v2 response")
        }

        try await sendFrame(
            .request(DaemonRPCRequest(id: "ping-v2", method: "daemon.ping", token: nil)),
            over: v2Stream
        )
        if case let .response(p2Resp) = try await v2Reader.nextFrame() {
            XCTAssertTrue(p2Resp.ok)
            XCTAssertEqual(p2Resp.result?.objectValue?["pong"]?.boolValue, true)
        } else {
            XCTFail("Expected tokenless daemon.ping to succeed after authenticated daemon.hello")
        }
    }

    // MARK: - 3. DaemonEventHub Ring Replay, Buffer Eviction & Restart Snapshot

    func testEventHub512RingReplayAndSnapshotRequiredReasons() async throws {
        let hub = DaemonEventHub(ringCapacity: 512, subscriberQueueCapacity: 600)

        // Emit 600 events -> ring buffer holds seq 89...600 (512 events).
        for i in 1 ... 600 {
            await hub.publish(topic: "agent.delta", payload: .object(["i": .int(i)]))
        }
        let current = await hub.currentSeq
        let oldest = await hub.oldestBufferedSeq
        XCTAssertEqual(current, 600)
        XCTAssertEqual(oldest, 89)

        // Case A: lastSeenSeq == oldest - 1 (88) -> replays exact 512 events (89...600).
        let replayCaptured = PlatformLockedState<[DaemonEventFrame]>(initialState: [])
        let replayDone = expectation(description: "replayed 512 frames")
        let subA = UUID()
        let respA = await hub.subscribe(
            subscriberID: subA,
            lastSeenSeq: 88,
            sendFrame: { frame in
                if case let .event(ev) = frame {
                    let count = replayCaptured.withLock { list -> Int in
                        list.append(ev)
                        return list.count
                    }
                    if count == 512 {
                        replayDone.fulfill()
                    }
                }
            }
        )
        XCTAssertEqual(respA.replayedCount, 512)
        XCTAssertFalse(respA.snapshotRequired)
        await fulfillment(of: [replayDone], timeout: 5.0)
        let replayed = replayCaptured.withLock { $0 }
        XCTAssertEqual(replayed.first?.seq, 89)
        XCTAssertEqual(replayed.last?.seq, 600)
        await hub.unsubscribe(subscriberID: subA)

        // Case B: lastSeenSeq == 87 (< oldest - 1) -> snapshot_required with reason "buffer_evicted".
        let evictedEvent = PlatformLockedState<DaemonEventFrame?>(initialState: nil)
        let evictedDone = expectation(description: "buffer_evicted snapshot received")
        let subB = UUID()
        let respB = await hub.subscribe(
            subscriberID: subB,
            lastSeenSeq: 87,
            sendFrame: { frame in
                if case let .event(ev) = frame {
                    evictedEvent.withLock { $0 = ev }
                    evictedDone.fulfill()
                }
            }
        )
        XCTAssertTrue(respB.snapshotRequired)
        XCTAssertEqual(respB.snapshotReason, "buffer_evicted")
        XCTAssertEqual(respB.replayedCount, 0)
        await fulfillment(of: [evictedDone], timeout: 2.0)
        let gotEvicted = try XCTUnwrap(evictedEvent.withLock { $0 })
        XCTAssertEqual(gotEvicted.topic, "snapshot_required")
        XCTAssertEqual(gotEvicted.payload.objectValue?["reason"]?.stringValue, "buffer_evicted")
        await hub.unsubscribe(subscriberID: subB)

        // Case C: lastSeenSeq > currentSeq (e.g. 999) -> snapshot_required with reason "daemon_restarted".
        let restartedEvent = PlatformLockedState<DaemonEventFrame?>(initialState: nil)
        let restartedDone = expectation(description: "daemon_restarted snapshot received")
        let subC = UUID()
        let respC = await hub.subscribe(
            subscriberID: subC,
            lastSeenSeq: 999,
            sendFrame: { frame in
                if case let .event(ev) = frame {
                    restartedEvent.withLock { $0 = ev }
                    restartedDone.fulfill()
                }
            }
        )
        XCTAssertTrue(respC.snapshotRequired)
        XCTAssertEqual(respC.snapshotReason, "daemon_restarted")
        await fulfillment(of: [restartedDone], timeout: 2.0)
        let gotRestarted = try XCTUnwrap(restartedEvent.withLock { $0 })
        XCTAssertEqual(gotRestarted.topic, "snapshot_required")
        XCTAssertEqual(gotRestarted.payload.objectValue?["reason"]?.stringValue, "daemon_restarted")
        await hub.unsubscribe(subscriberID: subC)
    }

    // MARK: - 4. Slow Consumer Coalesced Backpressure & Disconnect Cleanup

    func testEventHubSlowConsumerCoalescingAndWriteFailureCleanup() async throws {
        let hub = DaemonEventHub(ringCapacity: 64, subscriberQueueCapacity: 4)
        let releaseSlowConsumer = AsyncBarrier(target: 1)
        let delivered = PlatformLockedState<[DaemonEventFrame]>(initialState: [])
        let slowSubID = UUID()

        _ = await hub.subscribe(
            subscriberID: slowSubID,
            sendFrame: { frame in
                if case let .event(ev) = frame {
                    let count = delivered.withLock { list -> Int in
                        list.append(ev)
                        return list.count
                    }
                    // Block on the first frame so the bounded queue (cap 4) overflows cleanly.
                    if count == 1 {
                        await releaseSlowConsumer.arriveAndWait()
                    }
                }
            }
        )

        // Publish first event and wait until slow consumer is blocked inside sendFrame.
        await hub.publish(topic: "agent.delta", payload: .int(1))
        await releaseSlowConsumer.waitUntilAllArrived()

        // Flood 40 more events while slow consumer is blocked -> overflows cap 4 into a single coalesced snapshot_required.
        for i in 2 ... 41 {
            await hub.publish(topic: "agent.delta", payload: .int(i))
        }

        // Release slow consumer and let it drain.
        await releaseSlowConsumer.releaseAll()
        try await Task.sleep(for: .milliseconds(50))

        let received = delivered.withLock { $0 }
        // First event + single coalesced snapshot_required (far fewer than 41 events!).
        XCTAssertEqual(received.count, 2)
        XCTAssertEqual(received[0].seq, 1)
        XCTAssertEqual(received[1].topic, "snapshot_required")
        XCTAssertEqual(received[1].payload.objectValue?["reason"]?.stringValue, "slow_consumer")

        await hub.unsubscribe(subscriberID: slowSubID)
        let countAfterUnsub = await hub.subscriberCount
        XCTAssertEqual(countAfterUnsub, 0)

        // Write failure automatically removes subscriber.
        let failingSubID = UUID()
        let disconnected = expectation(description: "onDisconnect invoked")
        _ = await hub.subscribe(
            subscriberID: failingSubID,
            sendFrame: { _ in
                throw PlatformIPCError.writeFailed(code: 32)
            },
            onDisconnect: { _ in
                disconnected.fulfill()
            }
        )
        await hub.publish(topic: "agent.state", payload: .string("ping"))
        await fulfillment(of: [disconnected], timeout: 2.0)
        let countAfterFail = await hub.subscriberCount
        XCTAssertEqual(countAfterFail, 0)
    }

    // MARK: - 5. Interactive Round-Trip, Timeout & Disconnect Fail-Closed

    func testInteractiveRoundTripAndFailClosedTimeoutAndDisconnect() async throws {
        let dir = try makeTempDirectory()
        let endpoint = PlatformIPCEndpoint.testEndpoint(at: dir.appendingPathComponent("daemon-int.sock"))
        let token = try DaemonLaunchToken.generate()
        let host = RepoPromptDaemonHost(
            configuration: DaemonHostConfiguration(
                endpoint: endpoint,
                tokenFileURL: dir.appendingPathComponent("daemon.token"),
                token: token
            )
        )
        try await host.start()
        defer { Task { await host.shutdown(checkpointWAL: false) } }

        // A. Zero subscribers -> immediately fails closed with .noAuthenticatedSubscribers.
        let noSubResult = await host.emitInteractionRequest(
            interactionId: "int-nosub",
            kind: "pi_extension_ui",
            sessionId: "sess-1",
            timeoutSeconds: 5,
            payload: .object(["tool": .string("bash")])
        )
        XCTAssertEqual(noSubResult, .noAuthenticatedSubscribers)

        // Connect and subscribe an authenticated v2 client.
        let stream = try PlatformIPCClient.connect(to: endpoint)
        let reader = StreamLineReader(stream: stream)
        try await sendFrame(
            .request(
                DaemonRPCRequest(
                    id: "h",
                    method: "daemon.hello",
                    token: token.rawValue,
                    params: ["clientProtocolVersion": .int(2)]
                )
            ),
            over: stream
        )
        _ = try await reader.nextFrame()

        try await sendFrame(
            .request(DaemonRPCRequest(id: "sub", method: "events.subscribe")),
            over: stream
        )
        _ = try await reader.nextFrame()

        // B. Live interactive round-trip + interaction.resolved broadcast.
        let decisionTask = Task {
            await host.emitInteractionRequest(
                interactionId: "int-approve",
                kind: "pi_extension_ui",
                sessionId: "sess-1",
                timeoutSeconds: 10,
                payload: .object(["tool": .string("edit")])
            )
        }

        let pushed = try await reader.nextFrame()
        guard case let .interactionRequest(reqFrame) = pushed else {
            XCTFail("Expected interaction_request frame, got \(String(describing: pushed))")
            return
        }
        XCTAssertEqual(reqFrame.interactionId, "int-approve")
        XCTAssertEqual(reqFrame.kind, "pi_extension_ui")

        try await sendFrame(
            .interactionResponse(
                DaemonInteractionResponseFrame(
                    interactionId: "int-approve",
                    decision: .object(["approved": .bool(true), "scope": .string("one_time")])
                )
            ),
            over: stream
        )

        let resolution = await decisionTask.value
        guard case let .responded(decision, _) = resolution else {
            XCTFail("Expected .responded, got \(resolution)")
            return
        }
        XCTAssertEqual(decision.objectValue?["approved"]?.boolValue, true)

        // Verify interaction.resolved broadcast arrives.
        let resolvedEvent = try await reader.nextFrame()
        guard case let .event(ev) = resolvedEvent else {
            XCTFail("Expected interaction.resolved event, got \(String(describing: resolvedEvent))")
            return
        }
        XCTAssertEqual(ev.topic, "interaction.resolved")
        XCTAssertEqual(ev.payload.objectValue?["interactionId"]?.stringValue, "int-approve")
        XCTAssertEqual(ev.payload.objectValue?["status"]?.stringValue, "resolved")

        // C. Timeout fails closed with .timedOut.
        let timedOut = await host.emitInteractionRequest(
            interactionId: "int-timeout",
            kind: "tool_approval",
            sessionId: "sess-1",
            timeoutSeconds: 0.12,
            payload: .object(["cmd": .string("ls")])
        )
        XCTAssertEqual(timedOut, .timedOut)
        // Drain the interaction_request + interaction.resolved(timed_out) frames.
        _ = try await reader.nextFrame()
        _ = try await reader.nextFrame()

        // D. Disconnect while interaction is pending fails closed immediately.
        let disconnectTask = Task {
            await host.emitInteractionRequest(
                interactionId: "int-disconnect",
                kind: "ask_user",
                sessionId: "sess-1",
                timeoutSeconds: 15,
                payload: .object(["question": .string("Continue?")])
            )
        }
        let discFrame = try await reader.nextFrame()
        guard case let .interactionRequest(discReq) = discFrame, discReq.interactionId == "int-disconnect" else {
            XCTFail("Expected int-disconnect request frame")
            return
        }
        // Drop client connection without responding.
        stream.shutdownAndClose()

        let discResolution = await disconnectTask.value
        XCTAssertEqual(discResolution, .cancelled(reason: "all_clients_disconnected"))
    }

    // MARK: - 6. Bounded 32-RPC Concurrency Cap & Non-Starved Fast Path

    func test32OrdinaryRPCCapAndFastPathBypass() async throws {
        let dir = try makeTempDirectory()
        let endpoint = PlatformIPCEndpoint.testEndpoint(at: dir.appendingPathComponent("daemon-cap.sock"))
        let token = try DaemonLaunchToken.generate()
        let barrier = AsyncBarrier(target: 32)

        let config = DaemonHostConfiguration(
            endpoint: endpoint,
            tokenFileURL: dir.appendingPathComponent("daemon.token"),
            token: token,
            maxInFlightOrdinaryRPCs: 32,
            rpcInterceptor: { req in
                if req.method == "daemon.ping" {
                    await barrier.arriveAndWait()
                }
            }
        )
        let host = RepoPromptDaemonHost(configuration: config)
        try await host.start()
        defer { Task { await host.shutdown(checkpointWAL: false) } }

        let stream = try PlatformIPCClient.connect(to: endpoint)
        defer { stream.shutdownAndClose() }
        let reader = StreamLineReader(stream: stream)

        // Authenticate and subscribe.
        try await sendFrame(
            .request(
                DaemonRPCRequest(
                    id: "hello",
                    method: "daemon.hello",
                    token: token.rawValue,
                    params: ["clientProtocolVersion": .int(2)]
                )
            ),
            over: stream
        )
        _ = try await reader.nextFrame()

        try await sendFrame(
            .request(DaemonRPCRequest(id: "sub", method: "events.subscribe")),
            over: stream
        )
        _ = try await reader.nextFrame()

        // Create a session so we can test agent.stop_session fast path while 32 ordinary RPCs are blocked.
        try await sendFrame(
            .request(DaemonRPCRequest(id: "create-s", method: "agent.create_session", params: ["providerId": .string("pi")])),
            over: stream
        )
        var sessionId = ""
        while sessionId.isEmpty {
            if case let .response(resp) = try await reader.nextFrame(), resp.id == "create-s" {
                sessionId = try XCTUnwrap(resp.result?.objectValue?["summary"]?.objectValue?["id"]?.stringValue)
            }
        }

        // Launch 32 ordinary daemon.ping RPCs that all block on the barrier.
        for idx in 1 ... 32 {
            try await sendFrame(
                .request(DaemonRPCRequest(id: "slow-\(idx)", method: "daemon.ping")),
                over: stream
            )
        }
        await barrier.waitUntilAllArrived()

        // 33rd ordinary RPC must immediately fail with rate_limited.
        try await sendFrame(
            .request(DaemonRPCRequest(id: "slow-33", method: "daemon.ping")),
            over: stream
        )

        var rateLimitedResp: DaemonRPCResponse?
        while rateLimitedResp == nil {
            if case let .response(resp) = try await reader.nextFrame(), resp.id == "slow-33" {
                rateLimitedResp = resp
            }
        }
        XCTAssertEqual(rateLimitedResp?.ok, false)
        XCTAssertEqual(rateLimitedResp?.error?.code, "rate_limited")

        // While all 32 ordinary RPC slots are STILL saturated:
        // 1. interaction_response fast path MUST succeed immediately without starvation!
        let intTask = Task {
            await host.emitInteractionRequest(
                interactionId: "int-fastpath",
                kind: "pi_extension_ui",
                sessionId: sessionId,
                timeoutSeconds: 10,
                payload: .object(["tool": .string("bash")])
            )
        }
        var sawIntReq = false
        while !sawIntReq {
            if case let .interactionRequest(req) = try await reader.nextFrame(), req.interactionId == "int-fastpath" {
                sawIntReq = true
            }
        }
        try await sendFrame(
            .interactionResponse(
                DaemonInteractionResponseFrame(
                    interactionId: "int-fastpath",
                    decision: .object(["approved": .bool(true)])
                )
            ),
            over: stream
        )
        let intResolution = await intTask.value
        XCTAssertTrue(intResolution.isResponded)

        // 2. agent.stop_session fast path MUST succeed immediately without starvation!
        try await sendFrame(
            .request(DaemonRPCRequest(id: "stop-fast", method: "agent.stop_session", params: ["sessionId": .string(sessionId)])),
            over: stream
        )
        var stopResp: DaemonRPCResponse?
        while stopResp == nil {
            if case let .response(resp) = try await reader.nextFrame(), resp.id == "stop-fast" {
                stopResp = resp
            }
        }
        XCTAssertEqual(stopResp?.ok, true)
        XCTAssertEqual(stopResp?.result?.objectValue?["summary"]?.objectValue?["status"]?.stringValue, "stopped")

        // Release the 32 blocked ordinary RPCs and verify all 32 succeed.
        await barrier.releaseAll()
        var completedSlowIDs: Set<String> = []
        while completedSlowIDs.count < 32 {
            if case let .response(resp) = try await reader.nextFrame(), resp.id.hasPrefix("slow-") {
                XCTAssertTrue(resp.ok)
                completedSlowIDs.insert(resp.id)
            }
        }
        XCTAssertEqual(completedSlowIDs.count, 32)
    }
}
