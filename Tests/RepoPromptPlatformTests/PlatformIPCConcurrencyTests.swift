import Foundation
import RepoPromptPlatform
import XCTest

final class PlatformIPCConcurrencyTests: XCTestCase {
    private struct TestNDJSONFrame: Codable, Equatable {
        let index: Int
        let filler: String
    }

    private func makeEndpoint(name: String) throws -> (PlatformIPCEndpoint, URL) {
        let dir = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("rpce-ipc-conc-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }
        #if os(Windows)
            return (.windowsNamedPipe("rpce-ipc-conc-\(name)-\(UUID().uuidString.prefix(8))"), dir)
        #else
            return (.unixSocket(dir.appendingPathComponent("\(name).sock")), dir)
        #endif
    }

    func test64Concurrent8KiBNDJSONWritesWhileReadingSimultaneously() async throws {
        let (endpoint, _) = try makeEndpoint(name: "duplex")
        let server = NativePlatformIPCServer(endpoint: endpoint)

        let messageCount = 64
        let payloadLength = 8192
        let receivedFromClient = PlatformLockedState<[TestNDJSONFrame]>(initialState: [])
        let serverFinished = expectation(description: "server received all 64 frames")

        try server.start { stream in
            defer { stream.shutdownAndClose() }

            // Server simultaneously pushes 64 8 KiB NDJSON frames to client while reading 64 frames from client.
            let writerTask = Task {
                try await withThrowingTaskGroup(of: Void.self) { group in
                    for idx in 0 ..< messageCount {
                        group.addTask {
                            let filler = String(repeating: Character(UnicodeScalar(65 + (idx % 26))!), count: payloadLength)
                            let frame = TestNDJSONFrame(index: idx, filler: filler)
                            var line = try JSONEncoder().encode(frame)
                            line.append(0x0A)
                            try await stream.writeAll(line)
                        }
                    }
                    try await group.waitForAll()
                }
            }

            var buffer = Data()
            var parsed: [TestNDJSONFrame] = []
            while parsed.count < messageCount {
                guard let chunk = try? await stream.readChunk(maxBytes: 16384), !chunk.isEmpty else {
                    break
                }
                buffer.append(chunk)
                while let nl = buffer.firstIndex(of: 0x0A) {
                    let lineData = Data(buffer[..<nl])
                    buffer.removeSubrange(...nl)
                    if let decoded = try? JSONDecoder().decode(TestNDJSONFrame.self, from: lineData) {
                        parsed.append(decoded)
                    } else {
                        XCTFail("Server observed corrupted/interleaved NDJSON line of length \(lineData.count)")
                    }
                }
            }

            try? await writerTask.value
            let finalParsed = parsed
            receivedFromClient.withLock { $0 = finalParsed }
            serverFinished.fulfill()
        }
        defer { server.stopSync() }

        let client = try PlatformIPCClient.connect(to: endpoint)
        defer { client.shutdownAndClose() }

        // Client concurrently reads 64 server-pushed 8 KiB NDJSON frames while sending 64 8 KiB NDJSON frames.
        let clientReadTask = Task<[TestNDJSONFrame], Error> {
            var buffer = Data()
            var parsed: [TestNDJSONFrame] = []
            while parsed.count < messageCount {
                let chunk = try await client.readChunk(maxBytes: 16384)
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let nl = buffer.firstIndex(of: 0x0A) {
                    let lineData = Data(buffer[..<nl])
                    buffer.removeSubrange(...nl)
                    let decoded = try JSONDecoder().decode(TestNDJSONFrame.self, from: lineData)
                    parsed.append(decoded)
                }
            }
            return parsed
        }

        try await withThrowingTaskGroup(of: Void.self) { group in
            for idx in 0 ..< messageCount {
                group.addTask {
                    let filler = String(repeating: Character(UnicodeScalar(97 + (idx % 26))!), count: payloadLength)
                    let frame = TestNDJSONFrame(index: idx, filler: filler)
                    var line = try JSONEncoder().encode(frame)
                    line.append(0x0A)
                    try await client.writeAll(line)
                }
            }
            try await group.waitForAll()
        }

        let receivedFromServer = try await clientReadTask.value
        await fulfillment(of: [serverFinished], timeout: 10.0)

        let serverCaptured = receivedFromClient.withLock { $0 }
        XCTAssertEqual(serverCaptured.count, messageCount)
        XCTAssertEqual(Set(serverCaptured.map(\.index)), Set(0 ..< messageCount))
        for frame in serverCaptured {
            let expectedChar = try Character(XCTUnwrap(UnicodeScalar(97 + (frame.index % 26))))
            XCTAssertEqual(frame.filler.count, payloadLength)
            XCTAssertTrue(frame.filler.allSatisfy { $0 == expectedChar })
        }

        XCTAssertEqual(receivedFromServer.count, messageCount)
        XCTAssertEqual(Set(receivedFromServer.map(\.index)), Set(0 ..< messageCount))
        for frame in receivedFromServer {
            let expectedChar = try Character(XCTUnwrap(UnicodeScalar(65 + (frame.index % 26))))
            XCTAssertEqual(frame.filler.count, payloadLength)
            XCTAssertTrue(frame.filler.allSatisfy { $0 == expectedChar })
        }
    }

    #if !os(Windows) // Windows rpce_ipc shutdown/close race crashes the bundle (run 51447797351); tracked gap
        func testConcurrentShutdownAndCloseUnderActiveReadWriteLoad() async throws {
            let (endpoint, _) = try makeEndpoint(name: "close-race")
            let server = NativePlatformIPCServer(endpoint: endpoint)

            try server.start { stream in
                defer { stream.shutdownAndClose() }
                // Keep reading until peer disconnects or shuts down.
                while let chunk = try? await stream.readChunk(maxBytes: 4096), !chunk.isEmpty {
                    try? await stream.writeAll(chunk)
                }
            }
            defer { server.stopSync() }

            // Run repeated rounds where blocked readers + active writers race with concurrent shutdownAndClose()
            // while a bystander connection simultaneously verifies zero FD-reuse cross-talk.
            let bystander = try PlatformIPCClient.connect(to: endpoint)
            defer { bystander.shutdownAndClose() }

            let payload = Data(repeating: 0x58, count: 4096)
            for round in 0 ..< 25 {
                let stream = try PlatformIPCClient.connect(to: endpoint)

                await withTaskGroup(of: Void.self) { group in
                    // Blocked reader that must unblock cleanly via rpce_ipc_shutdown.
                    group.addTask {
                        _ = try? await stream.readChunk(maxBytes: 4096)
                    }

                    // Concurrent writers racing with close.
                    for _ in 0 ..< 4 {
                        group.addTask {
                            for _ in 0 ..< 8 {
                                do {
                                    try await stream.writeAll(payload)
                                } catch {
                                    break
                                }
                            }
                        }
                    }

                    // Concurrent close callers racing with active I/O.
                    for closer in 0 ..< 3 {
                        group.addTask {
                            if closer > 0 {
                                try? await Task.sleep(for: .milliseconds(1))
                            }
                            stream.shutdownAndClose()
                        }
                    }

                    await group.waitForAll()
                }

                // Subsequent operations on closed stream must immediately throw .closed.
                do {
                    _ = try await stream.readChunk(maxBytes: 64)
                    XCTFail("Expected PlatformIPCError.closed on round \(round)")
                } catch let error as PlatformIPCError {
                    XCTAssertEqual(error, .closed)
                }

                do {
                    try await stream.writeAll(Data("after-close".utf8))
                    XCTFail("Expected PlatformIPCError.closed on round \(round)")
                } catch let error as PlatformIPCError {
                    XCTAssertEqual(error, .closed)
                }

                // Verify bystander FD was never corrupted by FD reuse or spurious shutdown.
                let ping = Data("bystander-\(round)".utf8)
                try await bystander.writeAll(ping)
                let pong = try await bystander.readChunk(maxBytes: 64)
                XCTAssertEqual(pong, ping)
            }
        }
    #endif
}
