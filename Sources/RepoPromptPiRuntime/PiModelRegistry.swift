import Foundation
import RepoPromptAgentProviderContracts
import RepoPromptAIContracts
import RepoPromptSettingsCore

/// Discovered-model registry for the pi coding agent.
///
/// Mirrors the ACP discovered-models pattern with a pi-specific store: the
/// Settings connect probe captures `get_available_models` output and registers
/// it here; the Agent Mode catalog consults the resolved options before
/// falling back to the Default-only static list. Snapshots persist to the
/// configured `ProviderPreferenceBackingStore` (`UserDefaultsProviderPreferenceStore`
/// in the macOS app, `FileBackedProviderPreferenceStore` in the daemon) so
/// selections survive restarts without a fresh probe.
///
/// Exposed as an enum namespace (not a `static let shared` type) so the
/// modularization singleton ratchet stays flat while process-wide discovery
/// state remains available to Settings, catalog, and Agent Mode callers.
package enum PiModelRegistry {
    package struct ModelRecord: Codable, Equatable {
        package let id: String
        package let name: String
        package let provider: String
        package let reasoning: Bool
        package let contextWindow: Int
        package let inputTypes: [String]
        /// pi `thinkingLevelMap` effective levels (`off`…`max`) in canonical order.
        package let thinkingLevels: [String]

        package init(
            id: String,
            name: String,
            provider: String,
            reasoning: Bool,
            contextWindow: Int,
            inputTypes: [String] = ["text"],
            thinkingLevels: [String] = []
        ) {
            self.id = id
            self.name = name
            self.provider = provider
            self.reasoning = reasoning
            self.contextWindow = contextWindow
            self.inputTypes = inputTypes
            self.thinkingLevels = thinkingLevels
        }

        package init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            name = try container.decode(String.self, forKey: .name)
            provider = try container.decode(String.self, forKey: .provider)
            reasoning = try container.decode(Bool.self, forKey: .reasoning)
            contextWindow = try container.decode(Int.self, forKey: .contextWindow)
            inputTypes = try container.decodeIfPresent([String].self, forKey: .inputTypes) ?? ["text"]
            thinkingLevels = try container.decodeIfPresent([String].self, forKey: .thinkingLevels) ?? []
        }

        /// Stable picker value. Prefix with `provider/` so later `set_model` keeps
        /// the originating auth family (ids like `grok` collide across providers).
        package var catalogRawValue: String {
            let trimmedProvider = provider.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedProvider.isEmpty { return id }
            return "\(trimmedProvider)/\(id)"
        }

        package var catalogDisplayName: String {
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmedName.isEmpty ? id : trimmedName
        }
    }

    package static let storeKey = "PiDiscoveredModels"
    private static let store = Store()

    /// Configures the persistence backing store and resets cached in-memory records
    /// so the next read loads from the configured store.
    package static func configureBackingStore(_ backingStore: (any ProviderPreferenceBackingStore)?) {
        store.configureBackingStore(backingStore)
    }

    /// Registers a discovery snapshot. Returns whether the resolved records changed.
    @discardableResult
    package static func update(records: [ModelRecord]) -> Bool {
        store.update(records: records)
    }

    /// Merges `incoming` into the live snapshot without dropping other models.
    @discardableResult
    package static func upsert(records incoming: [ModelRecord]) -> Bool {
        guard !incoming.isEmpty else { return false }
        var merged = resolvedRecords()
        for record in incoming {
            if let index = merged.firstIndex(where: {
                $0.catalogRawValue.caseInsensitiveCompare(record.catalogRawValue) == .orderedSame
            }) {
                merged[index] = record
            } else {
                merged.append(record)
            }
        }
        return update(records: merged)
    }

    @discardableResult
    package static func updateThinkingLevels(forRaw rawModel: String, thinkingLevels: [String]) -> Bool {
        guard let existing = record(matchingRaw: rawModel) else { return false }
        let updated = ModelRecord(
            id: existing.id,
            name: existing.name,
            provider: existing.provider,
            reasoning: existing.reasoning || thinkingLevels.contains { $0 != "off" },
            contextWindow: existing.contextWindow,
            inputTypes: existing.inputTypes,
            thinkingLevels: thinkingLevels
        )
        return upsert(records: [updated])
    }

    package static func records(from descriptors: [PiProviderRuntimeBridge.ModelDescriptor]) -> [ModelRecord] {
        descriptors.map { model in
            ModelRecord(
                id: model.id,
                name: model.name,
                provider: model.provider,
                reasoning: model.reasoning,
                contextWindow: model.contextWindow,
                inputTypes: model.inputTypes,
                thinkingLevels: model.effectiveThinkingLevels().map(\.rawValue)
            )
        }
    }

    /// Discovered records, Default placeholder excluded.
    package static func resolvedRecords() -> [ModelRecord] {
        store.resolvedRecords()
    }

    package static func contains(rawModel: String) -> Bool {
        record(matchingRaw: rawModel) != nil
    }

    package static func contextWindow(forRaw rawModel: String) -> Int? {
        record(matchingRaw: rawModel)?.contextWindow
    }

    package static func record(matchingRaw rawModel: String) -> ModelRecord? {
        let normalized = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }
        let records = resolvedRecords()
        if let exact = records.first(where: {
            $0.catalogRawValue.caseInsensitiveCompare(normalized) == .orderedSame
        }) {
            return exact
        }
        return records.first {
            $0.id.caseInsensitiveCompare(normalized) == .orderedSame
        }
    }

    /// Thinking levels advertised for the selected model, in canonical pi order.
    /// Default / unknown models expose the standard `off`…`high` set so the picker
    /// is usable before a connect snapshot arrives.
    package static func thinkingLevels(forRaw rawModel: String) -> [PiProviderRuntimeBridge.ThinkingLevel] {
        let normalized = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.isEmpty || normalized == AgentModelDefaults.defaultModelRawValue {
            return Self.defaultThinkingLevels
        }
        guard let record = record(matchingRaw: normalized) else {
            return Self.defaultThinkingLevels
        }
        if !record.reasoning {
            return [.off]
        }
        let decoded = record.thinkingLevels.compactMap(PiProviderRuntimeBridge.ThinkingLevel.init(rawValue:))
        return decoded.isEmpty ? Self.defaultThinkingLevels : decoded
    }

    /// Codex-shaped effort options for the Agent Mode chip. pi `off` maps to
    /// `CodexReasoningEffort.none`; `ultra` is never advertised.
    package static func reasoningEffortOptions(forRaw rawModel: String) -> [CodexReasoningEffort] {
        thinkingLevels(forRaw: rawModel).map(codexEffort(for:))
    }

    package static func displayName(forThinkingLevelRaw raw: String?) -> String {
        let normalized = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if normalized.isEmpty {
            return CodexReasoningEffort.none.displayName
        }
        if let effort = CodexReasoningEffort.parse(normalized == "off" ? "none" : normalized) {
            return effort.displayName
        }
        return raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? CodexReasoningEffort.none.displayName
    }

    package static func piThinkingLevelRaw(fromCodexEffort effort: CodexReasoningEffort?) -> String {
        guard let effort else { return "off" }
        switch effort {
        case .none:
            return "off"
        case .minimal:
            return "minimal"
        case .low:
            return "low"
        case .medium:
            return "medium"
        case .high:
            return "high"
        case .xhigh:
            return "xhigh"
        case .max, .ultra, .persistent:
            return "max"
        }
    }

    package static func nativeEffortLevel(fromThinkingLevelRaw raw: String?) -> NativeAgentRuntimeEffortLevel? {
        switch raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "low": .low
        case "medium": .medium
        case "high": .high
        case "xhigh", "x-high": .xhigh
        case "max": .max
        default: nil
        }
    }

    private static let defaultThinkingLevels: [PiProviderRuntimeBridge.ThinkingLevel] = [
        .off, .minimal, .low, .medium, .high
    ]

    private static func codexEffort(for level: PiProviderRuntimeBridge.ThinkingLevel) -> CodexReasoningEffort {
        switch level {
        case .off: CodexReasoningEffort.none
        case .minimal: .minimal
        case .low: .low
        case .medium: .medium
        case .high: .high
        case .xhigh: .xhigh
        case .max: .max
        }
    }

    /// Whether the selected model advertises image input. Unknown / Default
    /// selections are treated as image-capable so a first-run connect snapshot
    /// that omitted `input` does not block composer attachments.
    package static func modelAcceptsImages(rawModel: String) -> Bool {
        let normalized = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.isEmpty || normalized == AgentModelDefaults.defaultModelRawValue {
            return true
        }
        guard let record = record(matchingRaw: normalized) else {
            return true
        }
        let types = record.inputTypes.map { $0.lowercased() }
        guard !types.isEmpty else { return true }
        return types.contains(where: { $0 == "image" || $0.hasPrefix("image/") })
    }

    /// Catalog options: the Default placeholder first, then discovered models.
    /// Returns `nil` when nothing has been discovered yet so the caller falls
    /// back to the static list.
    package static func resolvedOptions() -> [AgentModelOption]? {
        let records = resolvedRecords()
        guard !records.isEmpty else { return nil }
        let fallbackEfforts = reasoningEffortOptions(forRaw: AgentModelDefaults.defaultModelRawValue)
        let fallback = AgentModelOption(
            rawValue: AgentModelDefaults.defaultModelRawValue,
            displayName: AgentModelDefaults.defaultModelDisplayName,
            description: AgentModelDefaults.defaultModelDescription,
            isPlaceholderDefault: true,
            isProviderDefault: false,
            supportedReasoningEfforts: fallbackEfforts,
            defaultReasoningEffort: fallbackEfforts.first
        )
        let discovered = records.map { record in
            let efforts = reasoningEffortOptions(forRaw: record.catalogRawValue)
            return AgentModelOption(
                rawValue: record.catalogRawValue,
                displayName: record.catalogDisplayName,
                description: record.provider.isEmpty ? nil : record.provider,
                isPlaceholderDefault: false,
                isProviderDefault: false,
                supportedReasoningEfforts: efforts,
                defaultReasoningEffort: efforts.first
            )
        }
        return [fallback] + discovered
    }

    package static func clear() {
        store.clear()
    }

    // MARK: - Store

    private final class Store: @unchecked Sendable {
        private let lock = NSLock()
        private var backingStore: (any ProviderPreferenceBackingStore)?
        private var liveRecords: [ModelRecord] = []
        private var didLoadPersisted = false

        func configureBackingStore(_ newStore: (any ProviderPreferenceBackingStore)?) {
            lock.lock()
            backingStore = newStore
            liveRecords = []
            didLoadPersisted = false
            lock.unlock()
        }

        /// Registers a discovery snapshot. Returns whether the resolved records changed.
        @discardableResult
        func update(records: [ModelRecord]) -> Bool {
            let deduped = dedupe(records)
            let sorted = deduped.sorted {
                if $0.provider != $1.provider {
                    return $0.provider < $1.provider
                }
                return $0.id < $1.id
            }
            lock.lock()
            loadPersistedIfNeededLocked()
            let didChange = liveRecords != sorted
            if didChange {
                liveRecords = sorted
            }
            let currentBackingStore = backingStore
            lock.unlock()
            if didChange {
                persist(sorted, to: currentBackingStore)
            }
            return didChange
        }

        func resolvedRecords() -> [ModelRecord] {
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
            currentBackingStore?.set(nil as Data?, forKey: PiModelRegistry.storeKey)
        }

        private func dedupe(_ records: [ModelRecord]) -> [ModelRecord] {
            var seen = Set<String>()
            return records.filter { record in
                let key = record.catalogRawValue.lowercased()
                guard !seen.contains(key) else { return false }
                seen.insert(key)
                return true
            }
        }

        private func loadPersistedIfNeededLocked() {
            guard !didLoadPersisted else { return }
            didLoadPersisted = true
            guard let data = backingStore?.data(forKey: PiModelRegistry.storeKey),
                  let decoded = try? JSONDecoder().decode([ModelRecord].self, from: data)
            else { return }
            liveRecords = decoded
        }

        private func persist(_ records: [ModelRecord], to currentBackingStore: (any ProviderPreferenceBackingStore)?) {
            guard let currentBackingStore,
                  let data = try? JSONEncoder().encode(records)
            else { return }
            currentBackingStore.set(data, forKey: PiModelRegistry.storeKey)
        }
    }
}
