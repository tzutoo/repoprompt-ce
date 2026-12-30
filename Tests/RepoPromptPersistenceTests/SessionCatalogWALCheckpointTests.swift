import Foundation
@testable import RepoPromptPersistence
import XCTest

final class SessionCatalogWALCheckpointTests: XCTestCase {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rpce-wal-ckpt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }
        return dir
    }

    func testCheckpointWALTruncatesAfterConcurrentReadsAndAllowsSubsequentReads() async throws {
        let dir = try makeTempDirectory()
        let dbURL = dir.appendingPathComponent("session-catalog.sqlite", isDirectory: false)
        let store = try SessionCatalogStore(databaseURL: dbURL)

        let workspaceID = UUID()
        let workspace = SessionCatalogWorkspace(
            id: workspaceID,
            name: "WAL Test Workspace",
            directory: dir
        )
        _ = try await store.commit(
            operationID: UUID(),
            mutations: [.workspace(workspace, expected: .absent)]
        )

        var sessionIDs: [UUID] = []
        for idx in 0 ..< 16 {
            let sid = UUID()
            sessionIDs.append(sid)
            let record = SessionCatalogRecord(
                id: sid,
                workspaceID: workspaceID,
                filename: "AgentSession-\(sid.uuidString).json",
                name: "Session \(idx)",
                activityAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(idx)),
                metadata: Data("{\"idx\":\(idx)}".utf8)
            )
            _ = try await store.commit(
                operationID: UUID(),
                mutations: [.session(record, expected: .absent)]
            )
        }

        // Exercise concurrent reads through the persistent read-only `reader` connection
        // so SQLite establishes a WAL read mark before checkpointing.
        try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0 ..< 8 {
                group.addTask {
                    let page = try await store.sessions(workspaceID: workspaceID, limit: 100)
                    return page.records.count
                }
            }
            for try await count in group {
                XCTAssertEqual(count, 16)
            }
        }

        let walURL = URL(fileURLWithPath: dbURL.path + "-wal")
        let preCheckpointSize = (try? FileManager.default.attributesOfItem(atPath: walURL.path)[.size] as? NSNumber)?.intValue ?? 0
        XCTAssertGreaterThan(preCheckpointSize, 0, "Expected WAL file to hold committed frames before checkpoint")

        // Reader-safe truncate checkpoint must quiesce/close `reader` and succeed completely.
        let checkpointOK = try await store.checkpointWAL(truncate: true)
        XCTAssertTrue(checkpointOK)

        let postCheckpointSize = (try? FileManager.default.attributesOfItem(atPath: walURL.path)[.size] as? NSNumber)?.intValue ?? 0
        XCTAssertEqual(postCheckpointSize, 0, "Truncate checkpoint must reset WAL file size to 0 bytes")

        // Subsequent reads after checkpoint lazily reopen `reader` and return all committed facts.
        let reloaded = try await store.sessions(workspaceID: workspaceID, limit: 100)
        XCTAssertEqual(reloaded.records.count, 16)
        XCTAssertEqual(Set(reloaded.records.map(\.id)), Set(sessionIDs))
        let readCounters = await store.readCounters()
        XCTAssertGreaterThan(readCounters.statements, 0)
    }
}
