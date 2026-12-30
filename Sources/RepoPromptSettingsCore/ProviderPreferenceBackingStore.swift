import Foundation
import RepoPromptPlatform

/// App-free, cross-platform key-value preference backing store used by provider
/// registries and preferences so macOS app targets can bind `UserDefaults` while
/// headless daemons and unit tests use atomic JSON files or in-memory stores.
package protocol ProviderPreferenceBackingStore: Sendable {
    func data(forKey key: String) -> Data?
    func set(_ data: Data?, forKey key: String)
    func string(forKey key: String) -> String?
    func set(_ value: String?, forKey key: String)
    func stringDictionary(forKey key: String) -> [String: String]?
    func set(_ dictionary: [String: String]?, forKey key: String)
}

/// `UserDefaults`-backed store for the macOS app and isolated `UserDefaults(suiteName:)` tests.
package final class UserDefaultsProviderPreferenceStore: ProviderPreferenceBackingStore, @unchecked Sendable {
    package let defaults: UserDefaults

    package init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    package func data(forKey key: String) -> Data? {
        defaults.data(forKey: key)
    }

    package func set(_ data: Data?, forKey key: String) {
        if let data {
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    package func string(forKey key: String) -> String? {
        defaults.string(forKey: key)
    }

    package func set(_ value: String?, forKey key: String) {
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    package func stringDictionary(forKey key: String) -> [String: String]? {
        guard let raw = defaults.dictionary(forKey: key) else { return nil }
        return raw.reduce(into: [:]) { result, entry in
            if let value = entry.value as? String {
                result[entry.key] = value
            }
        }
    }

    package func set(_ dictionary: [String: String]?, forKey key: String) {
        if let dictionary {
            defaults.set(dictionary, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}

/// Atomic, file-locked JSON-backed preference store for cross-platform headless daemons
/// and isolated tests. Writes go to a sibling temporary file and replace via
/// `PlatformFileIO.atomicRename(from:to:)`.
package final class FileBackedProviderPreferenceStore: ProviderPreferenceBackingStore, @unchecked Sendable {
    private struct Document: Codable, Equatable {
        static let currentVersion = 1

        var version: Int = currentVersion
        var dataBase64: [String: String] = [:]
        var strings: [String: String] = [:]
        var stringDictionaries: [String: [String: String]] = [:]
    }

    package let url: URL
    private let lockURL: URL
    private let lock = NSLock()
    private let encoder: JSONEncoder
    private let decoder = JSONDecoder()

    package init(url: URL) {
        self.url = url
        lockURL = url.appendingPathExtension("lock")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.encoder = encoder
    }

    package func data(forKey key: String) -> Data? {
        withDocumentRead { document in
            guard let encoded = document.dataBase64[key] else { return nil }
            return Data(base64Encoded: encoded)
        }
    }

    package func set(_ data: Data?, forKey key: String) {
        mutateDocument { document in
            if let data {
                document.dataBase64[key] = data.base64EncodedString()
            } else {
                document.dataBase64.removeValue(forKey: key)
            }
        }
    }

    package func string(forKey key: String) -> String? {
        withDocumentRead { $0.strings[key] }
    }

    package func set(_ value: String?, forKey key: String) {
        mutateDocument { document in
            if let value {
                document.strings[key] = value
            } else {
                document.strings.removeValue(forKey: key)
            }
        }
    }

    package func stringDictionary(forKey key: String) -> [String: String]? {
        withDocumentRead { $0.stringDictionaries[key] }
    }

    package func set(_ dictionary: [String: String]?, forKey key: String) {
        mutateDocument { document in
            if let dictionary {
                document.stringDictionaries[key] = dictionary
            } else {
                document.stringDictionaries.removeValue(forKey: key)
            }
        }
    }

    private func withDocumentRead<T>(_ body: (Document) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        let document = loadDocumentUnlocked()
        return body(document)
    }

    private func mutateDocument(_ mutate: (inout Document) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        do {
            try PlatformFileIO.createPrivateDirectory(at: url.deletingLastPathComponent())
            try PlatformFileIO.withExclusiveLock(at: lockURL, nonBlocking: false) {
                var document = loadDocumentUnlocked()
                mutate(&document)
                try saveDocumentUnlocked(document)
            }
        } catch {
            // Preserve fail-safe non-throwing protocol contract; partial writes are prevented
            // by atomic temp-file replacement.
        }
    }

    private func loadDocumentUnlocked() -> Document {
        guard let raw = try? Data(contentsOf: url),
              let decoded = try? decoder.decode(Document.self, from: raw)
        else {
            return Document()
        }
        return decoded
    }

    private func saveDocumentUnlocked(_ document: Document) throws {
        let directory = url.deletingLastPathComponent()
        try PlatformFileIO.createPrivateDirectory(at: directory)
        let data = try encoder.encode(document)
        let tempURL = directory.appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
        do {
            try data.write(to: tempURL, options: [])
            try PlatformFileIO.atomicRename(from: tempURL, to: url)
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw error
        }
    }
}

/// Thread-safe in-memory backing store useful for app-free tests.
package final class InMemoryProviderPreferenceStore: ProviderPreferenceBackingStore, @unchecked Sendable {
    private let lock = NSLock()
    private var dataValues: [String: Data] = [:]
    private var stringValues: [String: String] = [:]
    private var dictionaryValues: [String: [String: String]] = [:]

    package init() {}

    package func data(forKey key: String) -> Data? {
        lock.withLock { dataValues[key] }
    }

    package func set(_ data: Data?, forKey key: String) {
        lock.withLock {
            if let data {
                dataValues[key] = data
            } else {
                dataValues.removeValue(forKey: key)
            }
        }
    }

    package func string(forKey key: String) -> String? {
        lock.withLock { stringValues[key] }
    }

    package func set(_ value: String?, forKey key: String) {
        lock.withLock {
            if let value {
                stringValues[key] = value
            } else {
                stringValues.removeValue(forKey: key)
            }
        }
    }

    package func stringDictionary(forKey key: String) -> [String: String]? {
        lock.withLock { dictionaryValues[key] }
    }

    package func set(_ dictionary: [String: String]?, forKey key: String) {
        lock.withLock {
            if let dictionary {
                dictionaryValues[key] = dictionary
            } else {
                dictionaryValues.removeValue(forKey: key)
            }
        }
    }
}
