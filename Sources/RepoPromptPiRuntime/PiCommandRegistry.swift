import Foundation
import RepoPromptSettingsCore

/// Last-seen `get_commands` snapshot for idle Pi slash suggestions.
///
/// Live Agent Mode sessions prefer the running controller. This registry keeps
/// Settings-connect and previous-run commands so `/` works before the first
/// managed `pi --mode rpc` process is up.
package enum PiCommandRegistry {
    package struct CommandRecord: Codable, Equatable {
        package let name: String
        package let description: String?
        package let source: String?

        package init(name: String, description: String? = nil, source: String? = nil) {
            self.name = name
            self.description = description
            self.source = source
        }
    }

    package static let storeKey = "PiDiscoveredCommands"
    private static let store = Store()

    /// Configures the persistence backing store and resets cached in-memory commands
    /// so the next read loads from the configured store.
    package static func configureBackingStore(_ backingStore: (any ProviderPreferenceBackingStore)?) {
        store.configureBackingStore(backingStore)
    }

    @discardableResult
    package static func update(commands: [PiProviderRuntimeBridge.DiscoveredCommand]) -> Bool {
        store.update(records: commands.map {
            CommandRecord(name: $0.name, description: $0.description, source: $0.source)
        })
    }

    package static func resolvedCommands() -> [PiProviderRuntimeBridge.DiscoveredCommand] {
        store.resolvedRecords().map {
            PiProviderRuntimeBridge.DiscoveredCommand(
                name: $0.name,
                description: $0.description,
                source: $0.source
            )
        }
    }

    package static func clear() {
        store.clear()
    }

    private final class Store: @unchecked Sendable {
        private let lock = NSLock()
        private var backingStore: (any ProviderPreferenceBackingStore)?
        private var liveRecords: [CommandRecord] = []
        private var didLoadPersisted = false

        func configureBackingStore(_ newStore: (any ProviderPreferenceBackingStore)?) {
            lock.lock()
            backingStore = newStore
            liveRecords = []
            didLoadPersisted = false
            lock.unlock()
        }

        @discardableResult
        func update(records: [CommandRecord]) -> Bool {
            let deduped = dedupe(records)
            lock.lock()
            loadPersistedIfNeededLocked()
            let didChange = liveRecords != deduped
            if didChange {
                liveRecords = deduped
            }
            let currentBackingStore = backingStore
            lock.unlock()
            if didChange {
                persist(deduped, to: currentBackingStore)
            }
            return didChange
        }

        func resolvedRecords() -> [CommandRecord] {
            lock.lock()
            defer { lock.unlock() }
            loadPersistedIfNeededLocked()
            return liveRecords
        }

        func clear() {
            lock.lock()
            liveRecords = []
            didLoadPersisted = true
            let currentBackingStore = backingStore
            lock.unlock()
            currentBackingStore?.set(nil as Data?, forKey: PiCommandRegistry.storeKey)
        }

        private func dedupe(_ records: [CommandRecord]) -> [CommandRecord] {
            var seen = Set<String>()
            return records.filter { record in
                let key = record.name.lowercased()
                guard !seen.contains(key) else { return false }
                seen.insert(key)
                return true
            }
        }

        private func loadPersistedIfNeededLocked() {
            guard !didLoadPersisted else { return }
            didLoadPersisted = true
            guard let data = backingStore?.data(forKey: PiCommandRegistry.storeKey),
                  let decoded = try? JSONDecoder().decode([CommandRecord].self, from: data)
            else { return }
            liveRecords = decoded
        }

        private func persist(_ records: [CommandRecord], to currentBackingStore: (any ProviderPreferenceBackingStore)?) {
            guard let currentBackingStore,
                  let data = try? JSONEncoder().encode(records)
            else { return }
            currentBackingStore.set(data, forKey: PiCommandRegistry.storeKey)
        }
    }
}
