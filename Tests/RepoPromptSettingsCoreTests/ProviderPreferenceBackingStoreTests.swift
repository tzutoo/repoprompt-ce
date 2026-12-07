import Foundation
import RepoPromptAIContracts
import RepoPromptSecureStorage
import RepoPromptSettingsCore
import XCTest

private final class InMemorySecurePlainStringStore: SecurePlainStringStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String] = [:]
    var readError: Error?

    func getPlainValue(for account: SecureStorageAccount, accessMode _: KeychainAccessMode) throws -> String? {
        try lock.withLock {
            if let readError { throw readError }
            return storage[account.identifier]
        }
    }

    func savePlainValue(_ value: String, for account: SecureStorageAccount, accessMode _: KeychainAccessMode) throws {
        lock.withLock {
            storage[account.identifier] = value
        }
    }

    func deletePlainValue(for account: SecureStorageAccount, accessMode _: KeychainAccessMode) throws {
        _ = lock.withLock {
            storage.removeValue(forKey: account.identifier)
        }
    }
}

final class ProviderPreferenceBackingStoreTests: XCTestCase {
    func testFileBackedStorePersistsDataStringsAndDictionariesAtomically() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rpce-pref-store-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("provider-preferences.json")
        let writer = FileBackedProviderPreferenceStore(url: fileURL)
        let sampleData = Data("hello-pi".utf8)

        writer.set(sampleData, forKey: "PiDiscoveredModels")
        writer.set("readOnly", forKey: "PiAgentPermissionLevel")
        writer.set(["openai/gpt-5": "high"], forKey: "piAgent.thinking.lastUsedLevelByModelSlug")

        // A fresh instance reading the same file must observe all persisted entries.
        let reader = FileBackedProviderPreferenceStore(url: fileURL)
        XCTAssertEqual(reader.data(forKey: "PiDiscoveredModels"), sampleData)
        XCTAssertEqual(reader.string(forKey: "PiAgentPermissionLevel"), "readOnly")
        XCTAssertEqual(
            reader.stringDictionary(forKey: "piAgent.thinking.lastUsedLevelByModelSlug"),
            ["openai/gpt-5": "high"]
        )

        writer.set(nil as Data?, forKey: "PiDiscoveredModels")
        writer.set(nil as String?, forKey: "PiAgentPermissionLevel")
        writer.set(nil as [String: String]?, forKey: "piAgent.thinking.lastUsedLevelByModelSlug")
        XCTAssertNil(reader.data(forKey: "PiDiscoveredModels"))
        XCTAssertNil(reader.string(forKey: "PiAgentPermissionLevel"))
        XCTAssertNil(reader.stringDictionary(forKey: "piAgent.thinking.lastUsedLevelByModelSlug"))
    }

    func testAgentPermissionSecureStoreDefaultsFailClosedAndPersistsPiAndAntigravity() {
        let backing = InMemorySecurePlainStringStore()
        let store = AgentPermissionSecureStore(secureStrings: backing, notificationCenter: NotificationCenter())

        XCTAssertEqual(store.piPermissions().permissionLevel(), .mcpOnly)
        XCTAssertEqual(store.antigravityPermissions().permissionLevel(), .autoEdit)

        XCTAssertTrue(store.setPiPermissionLevel(.readOnly))
        XCTAssertTrue(store.setAntigravityPermissionLevel(.yolo))

        let reloaded = AgentPermissionSecureStore(secureStrings: backing, notificationCenter: NotificationCenter())
        XCTAssertEqual(reloaded.piPermissions().permissionLevel(), .readOnly)
        XCTAssertEqual(reloaded.antigravityPermissions().permissionLevel(), .yolo)

        backing.readError = KeychainService.KeychainError.interactionNotAllowed
        reloaded.clearCachedDocuments()
        XCTAssertEqual(reloaded.piPermissions().permissionLevel(), .mcpOnly)
        XCTAssertEqual(reloaded.antigravityPermissions().permissionLevel(), .autoEdit)
        XCTAssertEqual(reloaded.diagnostic(for: .pi)?.kind, .keychainInteractionNotAllowed)
    }
}
