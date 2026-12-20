#if canImport(Combine)
    import Combine
#else
    import RepoPromptPlatform
#endif
import Foundation
#if canImport(os)
    import os
#endif
@testable import RepoPromptSettingsCore
import XCTest

#if canImport(Darwin)
    @MainActor
#endif
final class DeferredAgentModelsProfileSaveTests: XCTestCase {
    func testSlowWriteLeavesMainActorFreeAndLatestEditSurvivesQuitSettlement() async throws {
        let url = try await makeSettingsURL()
        let firstWriteStarted = expectation(description: "first profile snapshot reached the writer")
        let releaseFirstWrite = DispatchSemaphore(value: 0)
        defer { releaseFirstWrite.signal() }
        let store = await GlobalSettingsStore(fileStore: GlobalSettingsFileStore(fileURL: url, atomicWriter: { data, url in
            if data.range(of: Data("first edit".utf8)) != nil {
                XCTAssertFalse(Thread.isMainThread)
                firstWriteStarted.fulfill()
                guard releaseFirstWrite.wait(timeout: .now() + 10) == .success else {
                    XCTFail("The main actor did not release the paused writer")
                    throw CocoaError(.fileWriteUnknown)
                }
            }
            try data.write(to: url, options: .atomic)
        }))
        let initialBytes = try Data(contentsOf: url)

        let hoistedValue14 = await apply("first edit", to: store)
        XCTAssertTrue(hoistedValue14)
        await fulfillment(of: [firstWriteStarted], timeout: 5)
        let hoistedValue13 = await store.globalAgentModelsProfile().oracleReconciliationGuidance
        XCTAssertEqual(hoistedValue13, "first edit")
        let hoistedValue12 = await apply("second edit", to: store)
        XCTAssertTrue(hoistedValue12)
        let hoistedValue11 = await store.globalAgentModelsProfile().oracleReconciliationGuidance
        XCTAssertEqual(hoistedValue11, "second edit")
        XCTAssertEqual(try Data(contentsOf: url), initialBytes)
        let hoistedValue10 = await store.reloadFontScaleBodySizeFromDisk(normalize: { $0 })
        XCTAssertNil(hoistedValue10)
        await store.freezeDeferredProfileSavesForTermination()
        let hoistedValue9 = await apply("late edit", to: store)
        XCTAssertFalse(hoistedValue9)
        releaseFirstWrite.signal()

        await store.settleDeferredProfileSavesForTermination()
        let hoisted6 = await store.persistenceBlockReason
        XCTAssertNil(hoisted6)
        let onDisk = try GlobalSettingsFileStore(fileURL: url).load()
        XCTAssertEqual(onDisk.scalarPreferences?.modelSelection?.oracleReconciliationGuidance, "second edit")
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(raw["fixtureFutureField"] as? String, "keep me")
    }

    func testFailedDeferredWritePublishesBlockAndRetryKeepsTheLiveEdit() async throws {
        let url = try await makeSettingsURL()
        let rejectWrites = OSAllocatedUnfairLock(initialState: false)
        let store = await GlobalSettingsStore(fileStore: GlobalSettingsFileStore(fileURL: url, atomicWriter: { data, url in
            if rejectWrites.withLock({ $0 }) {
                throw CocoaError(.fileWriteNoPermission)
            }
            try data.write(to: url, options: .atomic)
        }))
        let initialBytes = try Data(contentsOf: url)
        rejectWrites.withLock { $0 = true }
        let failed = expectation(description: "deferred failure reached the main actor")
        let observation = await store.$persistenceBlockReason.sink { reason in
            if reason == .saveFailed {
                failed.fulfill()
            }
        }
        defer { observation.cancel() }

        let hoistedValue8 = await apply("keep this edit", to: store)
        XCTAssertTrue(hoistedValue8)
        await fulfillment(of: [failed], timeout: 5)
        let hoisted5 = await store.persistenceBlockReason
        XCTAssertEqual(hoisted5, .saveFailed)
        XCTAssertEqual(try Data(contentsOf: url), initialBytes)
        let hoistedValue7 = await store.globalAgentModelsProfile().oracleReconciliationGuidance
        XCTAssertEqual(hoistedValue7, "keep this edit")

        rejectWrites.withLock { $0 = false }
        let hoistedValue6 = await store.retryBlockedPersistenceSave()
        XCTAssertTrue(hoistedValue6)
        let hoisted4 = await store.persistenceBlockReason
        XCTAssertNil(hoisted4)
        let onDisk = try GlobalSettingsFileStore(fileURL: url).load()
        XCTAssertEqual(onDisk.scalarPreferences?.modelSelection?.oracleReconciliationGuidance, "keep this edit")
    }

    func testDeferredWriteRefusesAnExternalGeneration() async throws {
        let url = try await makeSettingsURL()
        let store = await GlobalSettingsStore(fileStore: GlobalSettingsFileStore(fileURL: url))
        let externalStore = await GlobalSettingsStore(fileStore: GlobalSettingsFileStore(fileURL: url))
        await externalStore.setAppearanceModeRaw("Dark")
        let externalBytes = try Data(contentsOf: url)

        let hoistedValue5 = await apply("stale edit", to: store)
        XCTAssertTrue(hoistedValue5)
        await store.freezeDeferredProfileSavesForTermination()
        await store.settleDeferredProfileSavesForTermination()
        let hoisted3 = await store.persistenceBlockReason
        XCTAssertEqual(hoisted3, .changedOnDisk)
        let hoistedValue4 = await store.retryBlockedPersistenceSave()
        XCTAssertFalse(hoistedValue4)
        XCTAssertEqual(try Data(contentsOf: url), externalBytes)
    }

    func testEncodingFailureBeforeAtomicWriteStillPublishesSaveFailure() async throws {
        let url = try await makeSettingsURL()
        let store = await GlobalSettingsStore(fileStore: GlobalSettingsFileStore(fileURL: url))
        let initialBytes = try Data(contentsOf: url)
        await store.setModelTemperature(.infinity, commit: false)

        let hoistedValue3 = await apply("unencodable snapshot", to: store)
        XCTAssertTrue(hoistedValue3)
        await store.freezeDeferredProfileSavesForTermination()
        await store.settleDeferredProfileSavesForTermination()
        let hoisted2 = await store.persistenceBlockReason
        XCTAssertEqual(hoisted2, .saveFailed)
        XCTAssertEqual(try Data(contentsOf: url), initialBytes)
    }

    func testRecoveryAfterQueuedSaveClearsFailurePreservesUnknownFields() throws {
        try MainActor.assumeIsolated {
            let url = try makeSettingsURL()
            let rejectWrites = OSAllocatedUnfairLock(initialState: false)
            let store = GlobalSettingsStore(fileStore: GlobalSettingsFileStore(fileURL: url, atomicWriter: { data, url in
                if rejectWrites.withLock({ $0 }) { throw CocoaError(.fileWriteNoPermission) }
                try data.write(to: url, options: .atomic)
            }))
            rejectWrites.withLock { $0 = true }
            store.setAppearanceModeRaw("Dark")
            XCTAssertEqual(store.persistenceBlockReason, .saveFailed)
            rejectWrites.withLock { $0 = false }

            XCTAssertTrue(apply("queued save", to: store))
            XCTAssertTrue(store.recoverBlockedPersistenceAfterBackup())
            XCTAssertNil(store.persistenceBlockReason)
            let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            XCTAssertEqual(raw["fixtureFutureField"] as? String, "keep me")
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.deletingLastPathComponent().appendingPathComponent("Backups").path))
        }
    }

    func testSynchronousSaveCommitsAfterQueuedProfileSnapshot() throws {
        try MainActor.assumeIsolated {
            let url = try makeSettingsURL()
            let store = GlobalSettingsStore(fileStore: GlobalSettingsFileStore(fileURL: url))
            XCTAssertTrue(apply("profile edit", to: store))
            store.setAppearanceModeRaw("Dark")

            let onDisk = try GlobalSettingsFileStore(fileURL: url).load()
            XCTAssertEqual(onDisk.scalarPreferences?.modelSelection?.oracleReconciliationGuidance, "profile edit")
            XCTAssertEqual(onDisk.scalarPreferences?.ui?.appearanceMode, "Dark")
        }
    }

    func testRapidDeferredEditsCoalesceIntermediateDiskWritesToLatestSnapshot() async throws {
        let url = try await makeSettingsURL()
        let firstWriteStarted = expectation(description: "first write paused")
        let releaseFirstWrite = DispatchSemaphore(value: 0)
        defer { releaseFirstWrite.signal() }
        let writeCount = OSAllocatedUnfairLock(initialState: 0)

        let store = await GlobalSettingsStore(fileStore: GlobalSettingsFileStore(fileURL: url, atomicWriter: { data, url in
            let currentWrite = writeCount.withLock { count -> Int in
                count += 1
                return count
            }
            if currentWrite == 1 {
                XCTAssertFalse(Thread.isMainThread)
                firstWriteStarted.fulfill()
                guard releaseFirstWrite.wait(timeout: .now() + 10) == .success else {
                    XCTFail("First write was not released")
                    throw CocoaError(.fileWriteUnknown)
                }
            }
            try data.write(to: url, options: .atomic)
        }))

        let hoistedValue2 = await apply("edit 1", to: store)
        XCTAssertTrue(hoistedValue2)
        await fulfillment(of: [firstWriteStarted], timeout: 5)

        for index in 2 ... 11 {
            let hoistedValue1 = await apply("edit \(index)", to: store)
            XCTAssertTrue(hoistedValue1)
        }
        releaseFirstWrite.signal()

        await store.freezeDeferredProfileSavesForTermination()
        await store.settleDeferredProfileSavesForTermination()

        let hoisted1 = await store.persistenceBlockReason
        XCTAssertNil(hoisted1)
        XCTAssertEqual(
            writeCount.withLock { $0 },
            2,
            "Intermediate deferred edits queued during an in-flight write must coalesce into one final disk write"
        )
        let onDisk = try GlobalSettingsFileStore(fileURL: url).load()
        XCTAssertEqual(onDisk.scalarPreferences?.modelSelection?.oracleReconciliationGuidance, "edit 11")
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(raw["fixtureFutureField"] as? String, "keep me")
    }

    func testModelOverrideReaderStartsWithDiskValuesAndTracksOnlyItsStore() async throws {
        let url = try await makeSettingsURL()
        let seed = await GlobalSettingsStore(fileStore: GlobalSettingsFileStore(fileURL: url))
        await seed.updateModelOverrides {
            $0.diffOverrides = ["old": true]
            $0.streamOverrides = ["old": false]
            $0.temperatureOverrides = ["old": 0.4]
            $0.responsesOverrides = ["old": true]
        }
        let store = await GlobalSettingsStore(fileStore: GlobalSettingsFileStore(fileURL: url))
        let reader = store.modelOverrideReader
        let initial = reader.snapshot
        XCTAssertEqual(initial.streamOverrides?["old"], false)
        XCTAssertEqual(initial.temperatureOverrides?["old"], 0.4)
        XCTAssertEqual(initial.responsesOverrides?["old"], true)

        // No suspension or chance for a deferred load before this first edit.
        await store.updateModelOverrides { $0.streamOverrides?["new"] = true }
        let current = await Task.detached { reader.snapshot }.value
        XCTAssertEqual(current.streamOverrides, ["old": false, "new": true])
        XCTAssertEqual(current.diffOverrides, ["old": true])
        XCTAssertEqual(current.temperatureOverrides, initial.temperatureOverrides)
        XCTAssertEqual(current.responsesOverrides, initial.responsesOverrides)
        XCTAssertEqual(try GlobalSettingsFileStore(fileURL: url).load().scalarPreferences?.modelOverrides, current)

        await store.setModelTemperatureOverrides([:], commit: false)
        XCTAssertNil(reader.snapshot.temperatureOverrides?["old"])
        XCTAssertEqual(seed.modelOverrideReader.snapshot.temperatureOverrides?["old"], 0.4)
        XCTAssertEqual(initial.streamOverrides, ["old": false])
    }

    @MainActor
    private func apply(_ guidance: String, to store: GlobalSettingsStore) -> Bool {
        var profile = store.globalAgentModelsProfile()
        profile.oracleReconciliationGuidance = guidance
        return store.setGlobalAgentModelsProfileWithDeferredSave(profile, contextBuilderWriteIntent: .userInitiated)
    }

    @MainActor
    private func makeSettingsURL() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DeferredAgentModelsProfileSaveTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("globalSettings.json")
        try GlobalSettingsFileStore(fileURL: url).save(GlobalSettingsDocument())
        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        raw["fixtureFutureField"] = "keep me"
        try JSONSerialization.data(withJSONObject: raw).write(to: url, options: .atomic)
        return url
    }
}
