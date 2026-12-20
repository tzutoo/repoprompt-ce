import Foundation
import Logging
import RepoPromptACPProviders
import RepoPromptAIContracts
import RepoPromptCodeMapCore
import RepoPromptDomainRuntime
import RepoPromptFileSystem
import RepoPromptFoundation
import RepoPromptMCPCore
import RepoPromptPersistence
import RepoPromptPiRuntime
import RepoPromptPlatform
import RepoPromptProcess
import RepoPromptRegexCore
import RepoPromptSecureStorage
import RepoPromptSettingsCore
import RepoPromptShared
import RepoPromptVCS
import RepoPromptWorkspaceContext

// MARK: - Durable File-Backed Secure Store (Isolated Profiles & Tests)

/// Sendable wrapper around `SecureKeysService` for system keyring / cross-platform secure storage.
private final class DaemonSystemSecurePlainStringStore: SecurePlainStringStoring, @unchecked Sendable {
    private let service: SecureKeysService

    var persistsValuesAcrossLaunches: Bool {
        service.persistsValuesAcrossLaunches
    }

    init(service: SecureKeysService = SecureKeysService()) {
        self.service = service
    }

    func getPlainValue(for account: SecureStorageAccount, accessMode: KeychainAccessMode) throws -> String? {
        try service.getPlainValue(for: account, accessMode: accessMode)
    }

    func savePlainValue(_ value: String, for account: SecureStorageAccount, accessMode: KeychainAccessMode) throws {
        try service.savePlainValue(value, for: account, accessMode: accessMode)
    }

    func deletePlainValue(for account: SecureStorageAccount, accessMode: KeychainAccessMode) throws {
        try service.deletePlainValue(for: account, accessMode: accessMode)
    }
}

/// Owner-private (`0600`) durable file-backed `SecurePlainStringStoring` used when a daemon runs
/// with an isolated profile/test directory so unit tests and headless profiles persist credentials
/// and permissions durably on disk without touching live user Keychain items.
package final class DaemonFileSecurePlainStringStore: SecurePlainStringStoring, @unchecked Sendable {
    package let fileURL: URL
    private let lock = NSLock()

    package var persistsValuesAcrossLaunches: Bool {
        true
    }

    package init(fileURL: URL) {
        self.fileURL = fileURL
    }

    package func getPlainValue(
        for account: SecureStorageAccount,
        accessMode _: KeychainAccessMode
    ) throws -> String? {
        lock.withLock {
            loadDictionaryLocked()[account.identifier]
        }
    }

    package func savePlainValue(
        _ value: String,
        for account: SecureStorageAccount,
        accessMode _: KeychainAccessMode
    ) throws {
        try lock.withLock {
            var dict = loadDictionaryLocked()
            dict[account.identifier] = value
            try persistDictionaryLocked(dict)
        }
    }

    package func deletePlainValue(
        for account: SecureStorageAccount,
        accessMode _: KeychainAccessMode
    ) throws {
        try lock.withLock {
            var dict = loadDictionaryLocked()
            dict.removeValue(forKey: account.identifier)
            try persistDictionaryLocked(dict)
        }
    }

    private func loadDictionaryLocked() -> [String: String] {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data)
        else {
            return [:]
        }
        return decoded
    }

    private func persistDictionaryLocked(_ dict: [String: String]) throws {
        let parent = fileURL.deletingLastPathComponent()
        #if os(Windows)
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        #else
            try FileManager.default.createDirectory(
                at: parent,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        #endif
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(dict)
        let tempURL = parent.appendingPathComponent(".\(fileURL.lastPathComponent).\(UUID().uuidString).tmp")
        try data.write(to: tempURL, options: [])
        #if !os(Windows)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempURL.path)
        #endif
        do {
            try PlatformFileIO.atomicRename(from: tempURL, to: fileURL)
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw error
        }
        #if !os(Windows)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        #endif
    }
}

// MARK: - Selection, CodeMap & Workspace Records

package struct DaemonLineSlice: Codable, Sendable, Equatable {
    package let startLine: Int
    package let endLine: Int

    package init(startLine: Int, endLine: Int) {
        self.startLine = max(1, startLine)
        self.endLine = max(self.startLine, endLine)
    }
}

package enum DaemonSelectionMode: String, Codable, Sendable {
    case full
    case slice
    case codemap
    case autoMap = "auto_map"
}

package struct DaemonWorkspaceSelectionEntry: Codable, Sendable, Equatable {
    package var path: String
    package var mode: DaemonSelectionMode
    package var slices: [DaemonLineSlice]

    package init(
        path: String,
        mode: DaemonSelectionMode = .full,
        slices: [DaemonLineSlice] = []
    ) {
        self.path = path
        self.mode = mode
        self.slices = slices
    }
}

package struct DaemonWorkspaceRecord: Codable, Sendable, Equatable {
    package let id: String
    package let catalogUUID: UUID
    package var name: String
    package var rootPaths: [String]
    package var colorID: String?
    package var selections: [DaemonWorkspaceSelectionEntry]
    package var promptText: String
    package var copyCustomizations: CopyCustomizations

    package var selectedPaths: [String] {
        selections.map(\.path)
    }
}

package struct DaemonCodeMapRootStatus: Codable, Sendable, Equatable {
    package var rootPath: String
    package var state: String // "idle" | "indexing" | "ready" | "paused" | "error"
    package var indexedFiles: Int
    package var totalSupportedFiles: Int
    package var paused: Bool
    package var lastError: String?
}

package struct DaemonCodeMapFileStructure: Codable, Sendable, Equatable {
    package let path: String
    package let language: String
    package let apiDescription: String
    package let definedTypeNames: [String]
    package let tokenCount: Int
}

package struct DaemonOverseerRecord: Codable, Sendable, Equatable {
    package let id: String
    package let overseerSessionId: String
    package let targetSessionId: String
    package var active: Bool
    package var snoozedUntilISO8601: String?
    package var lastWakeISO8601: String?
}

package struct DaemonMCPToolPolicyEntry: Codable, Sendable, Equatable {
    package let name: String
    package var enabled: Bool
    package var policy: String // "allow" | "ask" | "deny"
}

package enum DaemonEngineError: Error, Sendable {
    case invalidParams(String)
    case noWorkspace
    case workspaceNotFound(String)
    case accessDenied(String)
    case invalidRegex(String)
    case readFailed(String)
    case vcsFailed(String)
    case linkNotFound(String)
    case persistenceFailed(String)
}

// MARK: - DaemonEngineContainer

/// Composes the real cross-platform first-party RepoPrompt CE engines once per resident daemon
/// instance, isolated cleanly to the daemon's profile/state directory.
package actor DaemonEngineContainer {
    package struct StorageLayout: Sendable {
        package let stateDirectory: URL
        package let settingsFileURL: URL
        package let daemonSettingsURL: URL
        package let sessionCatalogURL: URL
        package let sessionsDirectory: URL
        package let workspacesDirectory: URL
        package let overseerDirectory: URL
        package let overseerDatabaseURL: URL
        package let providerPreferencesURL: URL
        package let secureStoreFileURL: URL

        package init(stateDirectory: URL) {
            self.stateDirectory = stateDirectory
            settingsFileURL = stateDirectory
                .appendingPathComponent("Settings", isDirectory: true)
                .appendingPathComponent(GlobalSettingsFileStore.filename, isDirectory: false)
            daemonSettingsURL = stateDirectory
                .appendingPathComponent("Settings", isDirectory: true)
                .appendingPathComponent("daemonSettings.json", isDirectory: false)
            sessionCatalogURL = stateDirectory
                .appendingPathComponent("Catalog", isDirectory: true)
                .appendingPathComponent("session-catalog.sqlite", isDirectory: false)
            sessionsDirectory = stateDirectory
                .appendingPathComponent("Sessions", isDirectory: true)
            workspacesDirectory = stateDirectory
                .appendingPathComponent("Workspaces", isDirectory: true)
            overseerDirectory = stateDirectory
                .appendingPathComponent("Overseer", isDirectory: true)
            overseerDatabaseURL = overseerDirectory
                .appendingPathComponent("overseer-continuity.sqlite", isDirectory: false)
            providerPreferencesURL = stateDirectory
                .appendingPathComponent("Preferences", isDirectory: true)
                .appendingPathComponent("provider-preferences.json", isDirectory: false)
            secureStoreFileURL = stateDirectory
                .appendingPathComponent("Secure", isDirectory: true)
                .appendingPathComponent("daemon-secure-store.json", isDirectory: false)
        }
    }

    package struct CredentialSpec: Sendable {
        package let id: String
        package let label: String
        package let envKeys: [String]
        package let account: SecureStorageAccount
    }

    package static let allCredentialSpecs: [CredentialSpec] = [
        CredentialSpec(id: "openai", label: "OpenAI API Key", envKeys: ["OPENAI_API_KEY"], account: .openAIAPI),
        CredentialSpec(id: "anthropic", label: "Anthropic API Key", envKeys: ["ANTHROPIC_API_KEY"], account: .anthropicAPI),
        CredentialSpec(id: "openrouter", label: "OpenRouter API Key", envKeys: ["OPENROUTER_API_KEY"], account: .openRouterAPI),
        CredentialSpec(id: "gemini", label: "Google Gemini API Key", envKeys: ["GEMINI_API_KEY", "GOOGLE_API_KEY"], account: .geminiAPI),
        CredentialSpec(id: "deepseek", label: "DeepSeek API Key", envKeys: ["DEEPSEEK_API_KEY"], account: .deepSeekAPI),
        CredentialSpec(id: "groq", label: "Groq API Key", envKeys: ["GROQ_API_KEY"], account: .groqAPI),
        CredentialSpec(id: "fireworks", label: "Fireworks API Key", envKeys: ["FIREWORKS_API_KEY"], account: .fireworksAPI),
        CredentialSpec(id: "grok", label: "xAI Grok API Key", envKeys: ["XAI_API_KEY", "GROK_API_KEY"], account: .grokAPI),
        CredentialSpec(id: "zai", label: "Z.AI API Key", envKeys: ["ZAI_API_KEY", "ZHIPU_API_KEY"], account: .zAIAPI),
        CredentialSpec(id: "azure", label: "Azure OpenAI API Key", envKeys: ["AZURE_OPENAI_API_KEY"], account: .azureAPI),
        CredentialSpec(id: "ollama", label: "Ollama Host URL", envKeys: ["OLLAMA_HOST", "OLLAMA_BASE_URL"], account: .ollamaURL),
        CredentialSpec(id: "custom-openai", label: "Custom OpenAI API Key", envKeys: ["CUSTOM_OPENAI_API_KEY", "CUSTOM_OPENAI_BASE_URL"], account: .customProviderAPI)
    ]

    package static let credentialSpecByID: [String: CredentialSpec] = Dictionary(
        uniqueKeysWithValues: allCredentialSpecs.map { ($0.id, $0) }
    )

    package nonisolated let layout: StorageLayout
    package nonisolated let profile: String
    package nonisolated let preferenceStore: FileBackedProviderPreferenceStore
    package nonisolated let secureStringStore: any SecurePlainStringStoring & Sendable
    package nonisolated let permissionStore: AgentPermissionSecureStore
    package nonisolated let acpModelRegistry: AgentACPModelRegistry
    package nonisolated let pidRegistry: DaemonExpectedAgentPIDRegistry
    package nonisolated let sessionCatalog: SessionCatalogStore?
    package nonisolated let overseerStore: OverseerContinuityStore

    private let eventHub: DaemonEventHub
    private let logger: Logger
    private let globalSettingsFileStore: GlobalSettingsFileStore
    private var globalSettingsDocument: GlobalSettingsDocument
    private var daemonSettingsExtras: [String: DaemonJSONValue] = [:]
    private var settingsSnapshot = DaemonSettingsSnapshot()

    private var workspaces: [String: DaemonWorkspaceRecord] = [:]
    private var activeWorkspaceID: String?
    private var directoryWatchers: [String: PlatformDirectoryWatcher] = [:]
    private var codeMapStatuses: [String: DaemonCodeMapRootStatus] = [:]
    private var codeMapCache: [String: DaemonCodeMapFileStructure] = [:]

    private var overseerLinks: [String: DaemonOverseerRecord] = [:]
    private var overseerSnoozes: [String: Date] = [:]

    private var mcpRunning: Bool = true
    private var mcpToolPolicies: [String: DaemonMCPToolPolicyEntry] = [:]

    private static let defaultIgnoredDirectoryNames: Set<String> = [
        ".git", ".build", ".swiftpm", "node_modules", "target", "DerivedData", ".next", "dist", "__pycache__"
    ]

    package init(
        stateDirectory: URL,
        profile: String,
        eventHub: DaemonEventHub,
        secureStringStore: (any SecurePlainStringStoring & Sendable)? = nil,
        sessionCatalogOverride: SessionCatalogStore? = nil,
        useSystemKeychainByDefault: Bool = false,
        logger: Logger = Logger(label: "com.repoprompt.ce.daemon.engine")
    ) {
        let layout = StorageLayout(stateDirectory: stateDirectory)
        self.layout = layout
        self.profile = profile
        self.eventHub = eventHub
        self.logger = logger

        Self.ensurePrivateDirectories(layout)

        preferenceStore = FileBackedProviderPreferenceStore(url: layout.providerPreferencesURL)
        if let secureStringStore {
            self.secureStringStore = secureStringStore
        } else if useSystemKeychainByDefault {
            self.secureStringStore = DaemonSystemSecurePlainStringStore()
        } else {
            self.secureStringStore = DaemonFileSecurePlainStringStore(fileURL: layout.secureStoreFileURL)
        }
        permissionStore = AgentPermissionSecureStore(
            secureStrings: self.secureStringStore,
            notificationCenter: NotificationCenter()
        )
        acpModelRegistry = DaemonACPSessionHost.makeInMemoryModelRegistry()
        pidRegistry = DaemonExpectedAgentPIDRegistry()

        sessionCatalog = sessionCatalogOverride ?? (try? SessionCatalogStore(databaseURL: layout.sessionCatalogURL))
        overseerStore = OverseerContinuityStore(
            databaseURL: layout.overseerDatabaseURL,
            profile: profile.isEmpty ? "default" : profile
        )

        let settingsFileStore = GlobalSettingsFileStore(fileURL: layout.settingsFileURL)
        globalSettingsFileStore = settingsFileStore
        globalSettingsDocument = settingsFileStore.loadOrCreateDefault()

        // Initialize default MCP tool catalog policies.
        for toolName in MCPDomainToolCatalog.orderedToolNames {
            mcpToolPolicies[toolName] = DaemonMCPToolPolicyEntry(
                name: toolName,
                enabled: true,
                policy: "allow"
            )
        }

        // Load persisted daemon settings extras and workspaces from disk.
        let loadedExtras = Self.loadDaemonSettingsExtras(from: layout.daemonSettingsURL)
        daemonSettingsExtras = loadedExtras
        settingsSnapshot = Self.projectSettingsSnapshot(from: loadedExtras)

        let loadedWorkspaces = Self.loadPersistedWorkspaces(from: layout.workspacesDirectory)
        for ws in loadedWorkspaces {
            workspaces[ws.id] = ws
        }
        activeWorkspaceID = loadedWorkspaces.first?.id

        // Load persisted overseer links from OverseerContinuityStore if present.
        if let rows = try? overseerStore.rows(kind: .link) {
            for row in rows {
                if let record = try? JSONDecoder().decode(DaemonOverseerRecord.self, from: row.payload) {
                    var mutable = record
                    if row.terminal {
                        mutable.active = false
                    }
                    overseerLinks[mutable.id] = mutable
                }
            }
        }
    }

    package func makeProviderCatalog(
        additionalSearchPaths: [String] = [],
        useDefaultSearchPaths: Bool = true
    ) -> DaemonProviderCatalog {
        let store = secureStringStore
        return DaemonProviderCatalog(
            acpModelRegistry: acpModelRegistry,
            piModelRecordsProvider: { PiModelRegistry.resolvedRecords() },
            preferenceStore: preferenceStore,
            permissionStore: permissionStore,
            credentialLookup: { account in
                try? store.getPlainValue(
                    for: account,
                    accessMode: .nonInteractive(reason: .backgroundAvailabilityCheck)
                )
            },
            additionalSearchPaths: additionalSearchPaths,
            useDefaultSearchPaths: useDefaultSearchPaths
        )
    }

    /// Durably checkpoints and truncates the `SessionCatalogStore` SQLite WAL (quiescing/closing
    /// the persistent read-only `reader` connection first).
    package func checkpointWAL(truncate: Bool = true) async -> Bool {
        guard let sessionCatalog else { return true }
        do {
            return try await sessionCatalog.checkpointWAL(truncate: truncate)
        } catch {
            logger.warning("SQLite WAL checkpoint failed", metadata: ["error": "\(error)"])
            return false
        }
    }

    package func stopWatchers() {
        for watcher in directoryWatchers.values {
            watcher.stop()
        }
        directoryWatchers.removeAll()
    }

    // MARK: - Workspaces & Directory Watchers

    package func listWorkspaces() -> [DaemonWorkspaceSummary] {
        workspaces.values
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            .map(Self.summary(for:))
    }

    package func activeWorkspaceIdentifier() -> String? {
        activeWorkspaceID
    }

    package func activeWorkspacePrimaryRoot(workspaceID: String? = nil) -> String? {
        guard let id = resolvedWorkspaceID(workspaceID), let ws = workspaces[id] else {
            return nil
        }
        return ws.rootPaths.first
    }

    package func workspaceRecord(workspaceID: String? = nil) -> DaemonWorkspaceRecord? {
        guard let id = resolvedWorkspaceID(workspaceID) else { return nil }
        return workspaces[id]
    }

    package func openWorkspace(
        path: String,
        name: String? = nil,
        explicitID: String? = nil
    ) async throws -> DaemonWorkspaceSummary {
        let canonicalRoot = Self.canonicalizedPath(path)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: canonicalRoot, isDirectory: &isDir), isDir.boolValue else {
            throw DaemonEngineError.invalidParams("Workspace root directory does not exist: \(path)")
        }

        let resolvedName = (name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? name!
            : URL(fileURLWithPath: canonicalRoot).lastPathComponent
        let id = explicitID ?? String(PlatformCrypto.sha256Hex(Data(canonicalRoot.utf8)).prefix(16))

        let record: DaemonWorkspaceRecord
        if var existing = workspaces[id] {
            if !existing.rootPaths.contains(canonicalRoot) {
                existing.rootPaths.append(canonicalRoot)
            }
            if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                existing.name = name
            }
            record = existing
        } else {
            let catalogUUID = Self.stableWorkspaceUUID(from: id)
            record = DaemonWorkspaceRecord(
                id: id,
                catalogUUID: catalogUUID,
                name: resolvedName,
                rootPaths: [canonicalRoot],
                colorID: nil,
                selections: [],
                promptText: "",
                copyCustomizations: CopyCustomizations()
            )
        }

        workspaces[id] = record
        activeWorkspaceID = id
        persistWorkspace(record)
        await syncWorkspaceToCatalog(record)
        ensureWatcherStarted(forRoot: canonicalRoot, workspaceID: id)
        initializeCodeMapStatus(forRoot: canonicalRoot)

        let summary = Self.summary(for: record)
        if let encoded = try? DaemonJSONValue.fromEncodable(summary) {
            _ = await eventHub.publish(topic: "workspace.fs", workspaceId: id, payload: encoded)
        }
        return summary
    }

    package func createWorkspace(
        name: String,
        rootPaths: [String],
        colorID: String? = nil
    ) async throws -> DaemonWorkspaceSummary {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw DaemonEngineError.invalidParams("Workspace 'name' must be non-empty.")
        }
        var canonicalRoots: [String] = []
        for raw in rootPaths {
            let resolved = Self.canonicalizedPath(raw)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: resolved, isDirectory: &isDir), isDir.boolValue else {
                throw DaemonEngineError.invalidParams("Root directory does not exist: \(raw)")
            }
            if !canonicalRoots.contains(resolved) {
                canonicalRoots.append(resolved)
            }
        }
        guard !canonicalRoots.isEmpty else {
            throw DaemonEngineError.invalidParams("At least one valid root path is required.")
        }

        let catalogUUID = UUID()
        let id = "ws-\(catalogUUID.uuidString.prefix(12).lowercased())"
        let record = DaemonWorkspaceRecord(
            id: id,
            catalogUUID: catalogUUID,
            name: trimmedName,
            rootPaths: canonicalRoots,
            colorID: colorID,
            selections: [],
            promptText: "",
            copyCustomizations: CopyCustomizations()
        )
        workspaces[id] = record
        activeWorkspaceID = id
        persistWorkspace(record)
        await syncWorkspaceToCatalog(record)
        for root in canonicalRoots {
            ensureWatcherStarted(forRoot: root, workspaceID: id)
            initializeCodeMapStatus(forRoot: root)
        }

        let summary = Self.summary(for: record)
        if let encoded = try? DaemonJSONValue.fromEncodable(summary) {
            _ = await eventHub.publish(topic: "workspace.fs", workspaceId: id, payload: encoded)
        }
        return summary
    }

    package func switchWorkspace(workspaceID: String) async throws -> DaemonWorkspaceSummary {
        guard let record = workspaces[workspaceID] else {
            throw DaemonEngineError.workspaceNotFound(workspaceID)
        }
        activeWorkspaceID = workspaceID
        let summary = Self.summary(for: record)
        if let encoded = try? DaemonJSONValue.fromEncodable(summary) {
            _ = await eventHub.publish(topic: "workspace.fs", workspaceId: workspaceID, payload: encoded)
        }
        return summary
    }

    package func deleteWorkspace(workspaceID: String) async throws {
        guard let removed = workspaces.removeValue(forKey: workspaceID) else {
            throw DaemonEngineError.workspaceNotFound(workspaceID)
        }
        if activeWorkspaceID == workspaceID {
            activeWorkspaceID = workspaces.keys.sorted().first
        }
        let wsFile = layout.workspacesDirectory.appendingPathComponent("\(workspaceID).json")
        try? FileManager.default.removeItem(at: wsFile)
        for root in removed.rootPaths {
            if !workspaces.values.contains(where: { $0.rootPaths.contains(root) }) {
                directoryWatchers.removeValue(forKey: root)?.stop()
            }
        }
        _ = await eventHub.publish(
            topic: "workspace.fs",
            workspaceId: workspaceID,
            payload: .object(["deleted": .bool(true), "workspaceId": .string(workspaceID)])
        )
    }

    package func addWorkspaceRoot(workspaceID: String?, path: String) async throws -> DaemonWorkspaceSummary {
        guard let id = resolvedWorkspaceID(workspaceID), var ws = workspaces[id] else {
            throw DaemonEngineError.noWorkspace
        }
        let canonical = Self.canonicalizedPath(path)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: canonical, isDirectory: &isDir), isDir.boolValue else {
            throw DaemonEngineError.invalidParams("Root directory does not exist: \(path)")
        }
        if !ws.rootPaths.contains(canonical) {
            ws.rootPaths.append(canonical)
        }
        workspaces[id] = ws
        persistWorkspace(ws)
        ensureWatcherStarted(forRoot: canonical, workspaceID: id)
        initializeCodeMapStatus(forRoot: canonical)

        let summary = Self.summary(for: ws)
        if let encoded = try? DaemonJSONValue.fromEncodable(summary) {
            _ = await eventHub.publish(topic: "workspace.fs", workspaceId: id, payload: encoded)
        }
        return summary
    }

    package func removeWorkspaceRoot(workspaceID: String?, path: String) async throws -> DaemonWorkspaceSummary {
        guard let id = resolvedWorkspaceID(workspaceID), var ws = workspaces[id] else {
            throw DaemonEngineError.noWorkspace
        }
        let canonical = Self.canonicalizedPath(path)
        ws.rootPaths.removeAll { $0 == canonical || $0 == path }
        workspaces[id] = ws
        persistWorkspace(ws)
        if !workspaces.values.contains(where: { $0.rootPaths.contains(canonical) }) {
            directoryWatchers.removeValue(forKey: canonical)?.stop()
        }
        let summary = Self.summary(for: ws)
        if let encoded = try? DaemonJSONValue.fromEncodable(summary) {
            _ = await eventHub.publish(topic: "workspace.fs", workspaceId: id, payload: encoded)
        }
        return summary
    }

    package func reorderWorkspaceRoots(workspaceID: String?, rootPaths: [String]) async throws -> DaemonWorkspaceSummary {
        guard let id = resolvedWorkspaceID(workspaceID), var ws = workspaces[id] else {
            throw DaemonEngineError.noWorkspace
        }
        let canonicalRequested = rootPaths.map(Self.canonicalizedPath)
        let existingSet = Set(ws.rootPaths)
        var reordered = canonicalRequested.filter { existingSet.contains($0) }
        for remaining in ws.rootPaths where !reordered.contains(remaining) {
            reordered.append(remaining)
        }
        ws.rootPaths = reordered
        workspaces[id] = ws
        persistWorkspace(ws)
        let summary = Self.summary(for: ws)
        if let encoded = try? DaemonJSONValue.fromEncodable(summary) {
            _ = await eventHub.publish(topic: "workspace.fs", workspaceId: id, payload: encoded)
        }
        return summary
    }

    package func setWorkspaceColor(workspaceID: String?, colorID: String?) async throws -> DaemonJSONValue {
        guard let id = resolvedWorkspaceID(workspaceID), var ws = workspaces[id] else {
            throw DaemonEngineError.noWorkspace
        }
        ws.colorID = colorID
        workspaces[id] = ws
        persistWorkspace(ws)
        let payload = DaemonJSONValue.object([
            "workspaceId": .string(id),
            "colorId": colorID.map(DaemonJSONValue.string) ?? .null
        ])
        _ = await eventHub.publish(topic: "workspace.fs", workspaceId: id, payload: payload)
        return payload
    }

    // MARK: - Filesystem Tree, Canonical Read & PCRE2 Search

    package func workspaceTree(
        workspaceID: String?,
        rootOverride: String? = nil,
        maxEntries: Int = 2000
    ) throws -> (rootPath: String, entries: [DaemonTreeEntry]) {
        guard let id = resolvedWorkspaceID(workspaceID),
              let ws = workspaces[id],
              let primaryRoot = ws.rootPaths.first
        else {
            throw DaemonEngineError.noWorkspace
        }

        let rootsToScan: [String]
        if let rootOverride, !rootOverride.isEmpty {
            let canonical = Self.canonicalizedPath(rootOverride)
            guard ws.rootPaths.contains(canonical) else {
                throw DaemonEngineError.accessDenied("Requested root is not registered in workspace.")
            }
            rootsToScan = [canonical]
        } else {
            rootsToScan = ws.rootPaths
        }

        let boundedMax = min(max(maxEntries, 1), 10000)
        var entries: [DaemonTreeEntry] = []
        let multiRoot = rootsToScan.count > 1

        for rootPath in rootsToScan {
            let remaining = boundedMax - entries.count
            guard remaining > 0 else { break }
            let scanned = Self.enumerateRootTree(
                rootPath: rootPath,
                prefixWithRootName: multiRoot,
                maxEntries: remaining
            )
            entries.append(contentsOf: scanned)
        }

        entries.sort { PlatformString.naturalCompare($0.relativePath, $1.relativePath) == .orderedAscending }
        return (primaryRoot, entries)
    }

    package func readFile(
        workspaceID: String?,
        rawPath: String,
        startLine: Int? = nil,
        lineCount: Int? = nil
    ) throws -> (path: String, content: String, totalLines: Int, tokens: Int) {
        let resolvedURL = try resolveContainedFileURL(workspaceID: workspaceID, rawPath: rawPath)
        let data: Data
        do {
            data = try Data(contentsOf: resolvedURL)
        } catch {
            throw DaemonEngineError.readFailed(error.localizedDescription)
        }

        let text: String
        if let decoded = decodeWorkspaceAutomaticV1(data) {
            text = decoded.string
        } else if let utf8 = String(data: data, encoding: .utf8) {
            text = utf8
        } else {
            throw DaemonEngineError.readFailed("File is binary or uses an unsupported text encoding.")
        }

        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let totalLines = lines.count
        let finalContent: String
        if let startLine {
            let clampedStart = max(1, startLine)
            let startIndex = clampedStart - 1
            if startIndex >= lines.count {
                finalContent = ""
            } else {
                let endIndex: Int = if let lineCount, lineCount > 0 {
                    min(lines.count, startIndex + lineCount)
                } else {
                    lines.count
                }
                finalContent = lines[startIndex ..< endIndex].joined(separator: "\n")
            }
        } else {
            finalContent = text
        }

        let tokens = TokenCalculationService.estimateTokens(for: finalContent)
        return (resolvedURL.path, finalContent, totalLines, tokens)
    }

    package func searchWorkspace(
        workspaceID: String?,
        query: String,
        mode: String = "both",
        isRegex: Bool = false,
        caseSensitive: Bool = false,
        globFilter: String? = nil,
        maxResults: Int = 100
    ) throws -> [DaemonSearchMatch] {
        guard let id = resolvedWorkspaceID(workspaceID),
              let ws = workspaces[id],
              !ws.rootPaths.isEmpty
        else {
            throw DaemonEngineError.noWorkspace
        }
        guard !query.isEmpty else {
            throw DaemonEngineError.invalidParams("Missing 'query' parameter.")
        }

        let pattern = isRegex ? query : PCRE2Literal.escapedPattern(for: query)
        let compiledRegex: PCRE2Regex
        do {
            compiledRegex = try RepoPromptPCRE2Adapter.compile(
                RepoPromptPCRE2CompileRequest(
                    pattern: pattern,
                    caseInsensitive: !caseSensitive,
                    multilineAnchors: true
                )
            )
        } catch {
            let failure = RepoPromptPCRE2Adapter.searchPatternError(from: error, pattern: query)
            throw DaemonEngineError.invalidRegex(failure.localizedDescription)
        }

        let globRegex: PCRE2Regex?
        if let globFilter, !globFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let globPattern = Self.globToRegex(globFilter)
            globRegex = try? RepoPromptPCRE2Adapter.compile(
                RepoPromptPCRE2CompileRequest(
                    pattern: globPattern,
                    caseInsensitive: true,
                    multilineAnchors: false
                )
            )
        } else {
            globRegex = nil
        }

        let boundedMax = min(max(maxResults, 1), 500)
        var results: [DaemonSearchMatch] = []
        let multiRoot = ws.rootPaths.count > 1

        for rootPath in ws.rootPaths {
            if results.count >= boundedMax { break }
            let entries = Self.enumerateRootTree(
                rootPath: rootPath,
                prefixWithRootName: false,
                maxEntries: 5000
            )
            let rootURL = URL(fileURLWithPath: rootPath, isDirectory: true)
            let rootName = rootURL.lastPathComponent

            for entry in entries where !entry.isDirectory {
                if results.count >= boundedMax { break }
                let displayPath = multiRoot ? "\(rootName)/\(entry.relativePath)" : entry.relativePath
                if let globRegex {
                    let matchedGlob = (try? globRegex.firstMatch(
                        in: entry.relativePath,
                        matchLimits: RepoPromptPCRE2MatchPolicy.pathSearchShortSubject
                    )) != nil
                    if !matchedGlob { continue }
                }

                if mode == "path" || mode == "both", (try? compiledRegex.firstMatch(
                    in: displayPath,
                    matchLimits: RepoPromptPCRE2MatchPolicy.pathSearchShortSubject
                )) != nil {
                    results.append(
                        DaemonSearchMatch(
                            relativePath: displayPath,
                            lineNumber: nil,
                            preview: displayPath
                        )
                    )
                    if mode == "path" || results.count >= boundedMax { continue }
                }

                if mode == "content" || mode == "both", entry.sizeBytes <= 1024 * 1024 {
                    let fileURL = rootURL.appendingPathComponent(entry.relativePath)
                    guard let data = try? Data(contentsOf: fileURL),
                          let decoded = decodeWorkspaceAutomaticV1(data)
                    else { continue }
                    let lines = decoded.string.split(separator: "\n", omittingEmptySubsequences: false)
                    for (index, line) in lines.enumerated() {
                        if (try? compiledRegex.firstMatch(
                            in: line,
                            matchLimits: RepoPromptPCRE2MatchPolicy.fileSearchLine
                        )) != nil {
                            let snippet = String(String(line).trimmingCharacters(in: .whitespaces).prefix(200))
                            results.append(
                                DaemonSearchMatch(
                                    relativePath: displayPath,
                                    lineNumber: index + 1,
                                    preview: snippet
                                )
                            )
                            if results.count >= boundedMax { break }
                        }
                    }
                }
            }
        }
        return results
    }

    // MARK: - Selection, Slices & Exact Token Accounting

    package func getSelection(workspaceID: String?) throws -> DaemonJSONValue {
        guard let id = resolvedWorkspaceID(workspaceID), let ws = workspaces[id] else {
            throw DaemonEngineError.noWorkspace
        }
        let entriesValue = (try? DaemonJSONValue.fromEncodable(ws.selections)) ?? .array([])
        return .object([
            "paths": .array(ws.selectedPaths.map(DaemonJSONValue.string)),
            "entries": entriesValue
        ])
    }

    package func setSelection(
        workspaceID: String?,
        paths: [String],
        mode: DaemonSelectionMode = .full
    ) async throws -> DaemonJSONValue {
        guard let id = resolvedWorkspaceID(workspaceID), var ws = workspaces[id] else {
            throw DaemonEngineError.noWorkspace
        }
        let existingByPath = Dictionary(uniqueKeysWithValues: ws.selections.map { ($0.path, $0) })
        var seen: Set<String> = []
        var updated: [DaemonWorkspaceSelectionEntry] = []
        for raw in paths {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            if let existing = existingByPath[trimmed] {
                updated.append(existing)
            } else {
                updated.append(DaemonWorkspaceSelectionEntry(path: trimmed, mode: mode, slices: []))
            }
        }
        ws.selections = updated
        workspaces[id] = ws
        persistWorkspace(ws)

        let entriesValue = (try? DaemonJSONValue.fromEncodable(ws.selections)) ?? .array([])
        let result = DaemonJSONValue.object([
            "paths": .array(ws.selectedPaths.map(DaemonJSONValue.string)),
            "entries": entriesValue
        ])
        _ = await eventHub.publish(topic: "workspace.selection", workspaceId: id, payload: result)
        return result
    }

    package func toggleSelection(
        workspaceID: String?,
        path: String,
        mode: DaemonSelectionMode = .full
    ) async throws -> DaemonJSONValue {
        guard let id = resolvedWorkspaceID(workspaceID), var ws = workspaces[id] else {
            throw DaemonEngineError.noWorkspace
        }
        if let idx = ws.selections.firstIndex(where: { $0.path == path }) {
            ws.selections.remove(at: idx)
        } else {
            ws.selections.append(DaemonWorkspaceSelectionEntry(path: path, mode: mode, slices: []))
        }
        workspaces[id] = ws
        persistWorkspace(ws)

        let entriesValue = (try? DaemonJSONValue.fromEncodable(ws.selections)) ?? .array([])
        let result = DaemonJSONValue.object([
            "paths": .array(ws.selectedPaths.map(DaemonJSONValue.string)),
            "entries": entriesValue
        ])
        _ = await eventHub.publish(topic: "workspace.selection", workspaceId: id, payload: result)
        return result
    }

    package func setSelectionMode(
        workspaceID: String?,
        path: String,
        mode: DaemonSelectionMode
    ) async throws -> DaemonJSONValue {
        guard let id = resolvedWorkspaceID(workspaceID), var ws = workspaces[id] else {
            throw DaemonEngineError.noWorkspace
        }
        if let idx = ws.selections.firstIndex(where: { $0.path == path }) {
            ws.selections[idx].mode = mode
            if mode != .slice {
                ws.selections[idx].slices = []
            }
        } else {
            ws.selections.append(DaemonWorkspaceSelectionEntry(path: path, mode: mode, slices: []))
        }
        workspaces[id] = ws
        persistWorkspace(ws)

        let entriesValue = (try? DaemonJSONValue.fromEncodable(ws.selections)) ?? .array([])
        let result = DaemonJSONValue.object([
            "paths": .array(ws.selectedPaths.map(DaemonJSONValue.string)),
            "entries": entriesValue
        ])
        _ = await eventHub.publish(topic: "workspace.selection", workspaceId: id, payload: result)
        return result
    }

    package func setSelectionSlices(
        workspaceID: String?,
        path: String,
        slices: [DaemonLineSlice]
    ) async throws -> DaemonJSONValue {
        guard let id = resolvedWorkspaceID(workspaceID), var ws = workspaces[id] else {
            throw DaemonEngineError.noWorkspace
        }
        let sorted = slices.sorted { $0.startLine < $1.startLine }
        if let idx = ws.selections.firstIndex(where: { $0.path == path }) {
            ws.selections[idx].slices = sorted
            ws.selections[idx].mode = sorted.isEmpty ? .full : .slice
        } else {
            ws.selections.append(
                DaemonWorkspaceSelectionEntry(
                    path: path,
                    mode: sorted.isEmpty ? .full : .slice,
                    slices: sorted
                )
            )
        }
        workspaces[id] = ws
        persistWorkspace(ws)

        let entriesValue = (try? DaemonJSONValue.fromEncodable(ws.selections)) ?? .array([])
        let result = DaemonJSONValue.object([
            "paths": .array(ws.selectedPaths.map(DaemonJSONValue.string)),
            "entries": entriesValue
        ])
        _ = await eventHub.publish(topic: "workspace.selection", workspaceId: id, payload: result)
        return result
    }

    package func clearSelectionSlices(workspaceID: String?, path: String?) async throws -> DaemonJSONValue {
        guard let id = resolvedWorkspaceID(workspaceID), var ws = workspaces[id] else {
            throw DaemonEngineError.noWorkspace
        }
        for idx in ws.selections.indices {
            if path == nil || ws.selections[idx].path == path {
                ws.selections[idx].slices = []
                if ws.selections[idx].mode == .slice {
                    ws.selections[idx].mode = .full
                }
            }
        }
        workspaces[id] = ws
        persistWorkspace(ws)

        let entriesValue = (try? DaemonJSONValue.fromEncodable(ws.selections)) ?? .array([])
        let result = DaemonJSONValue.object([
            "paths": .array(ws.selectedPaths.map(DaemonJSONValue.string)),
            "entries": entriesValue
        ])
        _ = await eventHub.publish(topic: "workspace.selection", workspaceId: id, payload: result)
        return result
    }

    package func clearSelection(workspaceID: String?) async throws -> DaemonJSONValue {
        guard let id = resolvedWorkspaceID(workspaceID), var ws = workspaces[id] else {
            throw DaemonEngineError.noWorkspace
        }
        ws.selections = []
        workspaces[id] = ws
        persistWorkspace(ws)
        let result = DaemonJSONValue.object(["paths": .array([]), "entries": .array([])])
        _ = await eventHub.publish(topic: "workspace.selection", workspaceId: id, payload: result)
        return result
    }

    package func selectionMetrics(workspaceID: String?) throws -> DaemonJSONValue {
        guard let id = resolvedWorkspaceID(workspaceID), let ws = workspaces[id] else {
            throw DaemonEngineError.noWorkspace
        }
        var fileTokens = 0
        var codemapTokens = 0
        var sliceCount = 0
        var fullCount = 0
        var codemapCount = 0
        var perFileMetrics: [DaemonJSONValue] = []

        for entry in ws.selections {
            guard let url = try? resolveContainedFileURL(workspaceID: id, rawPath: entry.path),
                  let data = try? Data(contentsOf: url),
                  let decoded = decodeWorkspaceAutomaticV1(data)
            else { continue }

            let fullFileTokens = TokenCalculationService.estimateTokens(for: decoded.string)
            let displayTokens: Int
            switch entry.mode {
            case .full:
                fullCount += 1
                displayTokens = fullFileTokens
                fileTokens += displayTokens
            case .slice:
                sliceCount += 1
                let sliced = Self.extractSlicesText(from: decoded.string, slices: entry.slices)
                displayTokens = TokenCalculationService.estimateTokens(for: sliced)
                fileTokens += displayTokens
            case .codemap, .autoMap:
                codemapCount += 1
                if let structure = extractCodeMapStructureSync(fileURL: url, displayPath: entry.path) {
                    displayTokens = structure.tokenCount
                    codemapTokens += displayTokens
                } else {
                    displayTokens = 0
                }
            }

            perFileMetrics.append(.object([
                "path": .string(entry.path),
                "mode": .string(entry.mode.rawValue),
                "tokens": .int(displayTokens),
                "fullTokens": .int(fullFileTokens),
                "sliceCount": .int(entry.slices.count)
            ]))
        }

        let breakdown = TokenCalculationService.calculateComponentBreakdown(
            promptText: ws.promptText,
            selectedInstructionsText: "",
            fileTreeText: "",
            gitDiffText: nil,
            metadataText: nil,
            duplicateUserInstructionsAtTop: false
        )
        let totalTokens = fileTokens + codemapTokens + breakdown.totalNonFile

        return .object([
            "totalTokens": .int(totalTokens),
            "fileTokens": .int(fileTokens),
            "codemapTokens": .int(codemapTokens),
            "promptTokens": .int(breakdown.prompt),
            "gitDiffTokens": .int(breakdown.gitDiff),
            "fullCount": .int(fullCount),
            "sliceCount": .int(sliceCount),
            "codemapCount": .int(codemapCount),
            "files": .array(perFileMetrics)
        ])
    }

    // MARK: - CodeMap (Real Tree-Sitter Extraction)

    package func codeMapStatus(workspaceID: String?) throws -> DaemonJSONValue {
        guard let id = resolvedWorkspaceID(workspaceID), let ws = workspaces[id] else {
            throw DaemonEngineError.noWorkspace
        }
        var statuses: [DaemonCodeMapRootStatus] = []
        for root in ws.rootPaths {
            if let existing = codeMapStatuses[root] {
                statuses.append(existing)
            } else {
                let initialized = computeRootCodeMapStatus(rootPath: root, paused: false)
                codeMapStatuses[root] = initialized
                statuses.append(initialized)
            }
        }
        let encoded = (try? DaemonJSONValue.fromEncodable(statuses)) ?? .array([])
        return .object(["roots": encoded])
    }

    package func setCodeMapPaused(workspaceID: String?, paused: Bool) async throws -> DaemonJSONValue {
        guard let id = resolvedWorkspaceID(workspaceID), let ws = workspaces[id] else {
            throw DaemonEngineError.noWorkspace
        }
        for root in ws.rootPaths {
            var status = codeMapStatuses[root] ?? computeRootCodeMapStatus(rootPath: root, paused: paused)
            status.paused = paused
            status.state = paused ? "paused" : "ready"
            codeMapStatuses[root] = status
        }
        let payload = try codeMapStatus(workspaceID: id)
        _ = await eventHub.publish(topic: "workspace.codemap", workspaceId: id, payload: payload)
        return payload
    }

    package func retryCodeMap(workspaceID: String?) async throws -> DaemonJSONValue {
        guard let id = resolvedWorkspaceID(workspaceID), let ws = workspaces[id] else {
            throw DaemonEngineError.noWorkspace
        }
        for root in ws.rootPaths {
            codeMapCache = codeMapCache.filter { !$0.key.hasPrefix(root) }
            let refreshed = computeRootCodeMapStatus(rootPath: root, paused: false, reindex: true)
            codeMapStatuses[root] = refreshed
        }
        let payload = try codeMapStatus(workspaceID: id)
        _ = await eventHub.publish(topic: "workspace.codemap", workspaceId: id, payload: payload)
        return payload
    }

    package func codeMapStructure(
        workspaceID: String?,
        paths: [String]? = nil
    ) throws -> DaemonJSONValue {
        guard let id = resolvedWorkspaceID(workspaceID), let ws = workspaces[id] else {
            throw DaemonEngineError.noWorkspace
        }
        let targetPaths = (paths?.isEmpty == false) ? paths! : ws.selectedPaths
        var structures: [DaemonCodeMapFileStructure] = []

        for rawPath in targetPaths {
            let url = try resolveContainedFileURL(workspaceID: id, rawPath: rawPath)
            if let structure = extractCodeMapStructureSync(fileURL: url, displayPath: rawPath) {
                structures.append(structure)
            }
        }
        let encoded = (try? DaemonJSONValue.fromEncodable(structures)) ?? .array([])
        return .object(["structures": encoded])
    }

    // MARK: - Prompt & CopyCustomizations Export

    package func getPrompt(workspaceID: String?) throws -> DaemonJSONValue {
        guard let id = resolvedWorkspaceID(workspaceID), let ws = workspaces[id] else {
            throw DaemonEngineError.noWorkspace
        }
        let customizations = (try? DaemonJSONValue.fromEncodable(ws.copyCustomizations)) ?? .null
        return .object([
            "text": .string(ws.promptText),
            "tokens": .int(TokenCalculationService.estimateTokens(for: ws.promptText)),
            "customizations": customizations
        ])
    }

    package func setPrompt(workspaceID: String?, text: String) async throws -> DaemonJSONValue {
        guard let id = resolvedWorkspaceID(workspaceID), var ws = workspaces[id] else {
            throw DaemonEngineError.noWorkspace
        }
        ws.promptText = text
        workspaces[id] = ws
        persistWorkspace(ws)

        let tokens = TokenCalculationService.estimateTokens(for: text)
        let result = DaemonJSONValue.object([
            "text": .string(text),
            "tokens": .int(tokens)
        ])
        _ = await eventHub.publish(
            topic: "workspace.selection",
            workspaceId: id,
            payload: .object(["promptLength": .int(text.count), "promptTokens": .int(tokens)])
        )
        return result
    }

    package func exportPrompt(
        workspaceID: String?,
        format: String = "xml",
        includeFileTree: Bool = false,
        includeCodemap: Bool = false,
        includeGitDiff: Bool = false
    ) throws -> DaemonPromptExportResponse {
        guard let id = resolvedWorkspaceID(workspaceID), let ws = workspaces[id] else {
            throw DaemonEngineError.noWorkspace
        }
        let normalizedFormat = format.lowercased() == "markdown" ? "markdown" : "xml"
        var sections: [String] = []
        var fileCount = 0

        if !ws.promptText.isEmpty {
            if normalizedFormat == "markdown" {
                sections.append("## Prompt\n\n\(ws.promptText)")
            } else {
                sections.append("<user_instructions>\n\(ws.promptText)\n</user_instructions>")
            }
        }

        if includeFileTree, let treeResult = try? workspaceTree(workspaceID: id, maxEntries: 500) {
            let treeLines = treeResult.entries.map { $0.isDirectory ? "\($0.relativePath)/" : $0.relativePath }.joined(separator: "\n")
            if !treeLines.isEmpty {
                if normalizedFormat == "markdown" {
                    sections.append("## File Tree\n\n```\n\(treeLines)\n```")
                } else {
                    sections.append("<file_map>\n\(treeLines)\n</file_map>")
                }
            }
        }

        var codemapBlocks: [String] = []
        for entry in ws.selections {
            guard let url = try? resolveContainedFileURL(workspaceID: id, rawPath: entry.path),
                  let data = try? Data(contentsOf: url),
                  let decoded = decodeWorkspaceAutomaticV1(data)
            else { continue }

            let relPath = displayRelativePath(for: url, in: ws)
            switch entry.mode {
            case .codemap, .autoMap:
                if let structure = extractCodeMapStructureSync(fileURL: url, displayPath: relPath) {
                    codemapBlocks.append("File: \(relPath)\n\(structure.apiDescription)")
                }
            case .slice:
                let content = Self.extractSlicesText(from: decoded.string, slices: entry.slices)
                fileCount += 1
                if normalizedFormat == "markdown" {
                    sections.append("### `\(relPath)` (sliced)\n\n```\n\(content)\n```")
                } else {
                    sections.append("<file path=\"\(relPath)\">\n\(content)\n</file>")
                }
            case .full:
                fileCount += 1
                if normalizedFormat == "markdown" {
                    sections.append("### `\(relPath)`\n\n```\n\(decoded.string)\n```")
                } else {
                    sections.append("<file path=\"\(relPath)\">\n\(decoded.string)\n</file>")
                }
            }
            if includeCodemap, entry.mode == .full,
               let structure = extractCodeMapStructureSync(fileURL: url, displayPath: relPath)
            {
                codemapBlocks.append("File: \(relPath)\n\(structure.apiDescription)")
            }
        }

        if !codemapBlocks.isEmpty {
            let joined = codemapBlocks.joined(separator: "\n\n")
            if normalizedFormat == "markdown" {
                sections.append("## Code Map\n\n```\n\(joined)\n```")
            } else {
                sections.append("<code_map>\n\(joined)\n</code_map>")
            }
        }

        if includeGitDiff,
           let diffText = try? vcsDiff(workspaceID: id, scope: "all", compareRef: nil, staged: false).diff,
           !diffText.isEmpty
        {
            if normalizedFormat == "markdown" {
                sections.append("## Git Diff\n\n```diff\n\(diffText)\n```")
            } else {
                sections.append("<git_diff>\n\(diffText)\n</git_diff>")
            }
        }

        let rendered = sections.joined(separator: "\n\n")
        let tokens = TokenCalculationService.estimateTokens(for: rendered)
        return DaemonPromptExportResponse(
            format: normalizedFormat,
            selectedFileCount: fileCount,
            totalEstimatedTokens: tokens,
            renderedText: rendered
        )
    }

    // MARK: - VCS / Git (Real RepoPromptVCS Porcelain V2 + Diff + Branches + Worktrees)

    package func vcsStatus(workspaceID: String?, rootPathOverride: String? = nil) throws -> DaemonJSONValue {
        let rootPath = try resolveVCSRoot(workspaceID: workspaceID, rootPathOverride: rootPathOverride)
        let result = Self.runGit(in: rootPath, arguments: ["status", "--porcelain=v2", "--branch", "-z"])
        guard result.exitCode == 0 else {
            let response = DaemonVCSStatusResponse(isGitRepo: false, branch: nil, clean: true, entries: [])
            return (try? DaemonJSONValue.fromEncodable(response)) ?? .null
        }
        do {
            let parsed = try GitStatusPorcelainV2Parser.parse(result.stdout)
            var entries: [DaemonVCSStatusEntry] = []
            for path in parsed.staged {
                entries.append(DaemonVCSStatusEntry(status: "A", path: path))
            }
            for path in parsed.modified where !parsed.staged.contains(path) {
                entries.append(DaemonVCSStatusEntry(status: "M", path: path))
            }
            for path in parsed.untracked {
                entries.append(DaemonVCSStatusEntry(status: "??", path: path))
            }
            let encodedEntries = (try? DaemonJSONValue.fromEncodable(entries)) ?? .array([])
            var obj: [String: DaemonJSONValue] = [
                "isGitRepo": .bool(true),
                "branch": parsed.branch.map(DaemonJSONValue.string) ?? .null,
                "clean": .bool(entries.isEmpty),
                "entries": encodedEntries,
                "rootPath": .string(rootPath)
            ]
            if let ahead = parsed.ahead { obj["ahead"] = .int(ahead) }
            if let behind = parsed.behind { obj["behind"] = .int(behind) }
            return .object(obj)
        } catch {
            let response = DaemonVCSStatusResponse(isGitRepo: false, branch: nil, clean: true, entries: [])
            return (try? DaemonJSONValue.fromEncodable(response)) ?? .null
        }
    }

    package func vcsBranches(workspaceID: String?, rootPathOverride: String? = nil) throws -> DaemonJSONValue {
        let rootPath = try resolveVCSRoot(workspaceID: workspaceID, rootPathOverride: rootPathOverride)
        let res = Self.runGit(in: rootPath, arguments: ["branch", "--format=%(HEAD)|%(refname:short)"])
        guard res.exitCode == 0 else {
            throw DaemonEngineError.vcsFailed(res.stderr.isEmpty ? "Not a git repository" : res.stderr)
        }
        var currentBranch: String?
        var branches: [String] = []
        for line in res.stdout.split(separator: "\n") {
            let parts = line.split(separator: "|", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let name = String(parts[1]).trimmingCharacters(in: .whitespaces)
            if parts[0] == "*" {
                currentBranch = name
            }
            branches.append(name)
        }
        return .object([
            "rootPath": .string(rootPath),
            "current": currentBranch.map(DaemonJSONValue.string) ?? .null,
            "branches": .array(branches.map(DaemonJSONValue.string))
        ])
    }

    package func vcsSwitchBranch(
        workspaceID: String?,
        branch: String,
        create: Bool = false,
        rootPathOverride: String? = nil
    ) async throws -> DaemonJSONValue {
        let trimmed = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DaemonEngineError.invalidParams("Missing 'branch' parameter.")
        }
        let rootPath = try resolveVCSRoot(workspaceID: workspaceID, rootPathOverride: rootPathOverride)
        let args = create ? ["checkout", "-b", trimmed] : ["checkout", trimmed]
        let res = Self.runGit(in: rootPath, arguments: args)
        guard res.exitCode == 0 else {
            throw DaemonEngineError.vcsFailed(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let statusPayload = try vcsStatus(workspaceID: workspaceID, rootPathOverride: rootPath)
        _ = await eventHub.publish(
            topic: "workspace.git",
            workspaceId: resolvedWorkspaceID(workspaceID),
            payload: statusPayload
        )
        return statusPayload
    }

    package func vcsDiff(
        workspaceID: String?,
        scope: String = "all",
        compareRef: String? = nil,
        staged: Bool = false,
        rootPathOverride: String? = nil
    ) throws -> (diff: String, rootPath: String) {
        let rootPath = try resolveVCSRoot(workspaceID: workspaceID, rootPathOverride: rootPathOverride)
        if scope == "none" {
            return ("", rootPath)
        }
        var args = ["diff", "--no-color"]
        if staged {
            args.append("--cached")
        }
        if let compareRef, !compareRef.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            args.append(compareRef)
        }
        if scope == "selected", let id = resolvedWorkspaceID(workspaceID), let ws = workspaces[id] {
            let selected = ws.selectedPaths
            if selected.isEmpty {
                return ("", rootPath)
            }
            args.append("--")
            args.append(contentsOf: selected)
        }
        let res = Self.runGit(in: rootPath, arguments: args)
        guard res.exitCode == 0 else {
            throw DaemonEngineError.vcsFailed(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return (res.stdout, rootPath)
    }

    package func vcsListWorktrees(workspaceID: String?, rootPathOverride: String? = nil) throws -> DaemonJSONValue {
        let rootPath = try resolveVCSRoot(workspaceID: workspaceID, rootPathOverride: rootPathOverride)
        let res = Self.runGit(in: rootPath, arguments: ["worktree", "list", "--porcelain"])
        guard res.exitCode == 0 else {
            throw DaemonEngineError.vcsFailed(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        var worktrees: [DaemonJSONValue] = []
        var currentPath: String?
        var currentHead: String?
        var currentBranch: String?

        func flush() {
            guard let path = currentPath else { return }
            let fallbackName = currentBranch ?? URL(fileURLWithPath: path).lastPathComponent
            let label = GitWorktreeDisplayLabelHumanizer.displayLabel(for: fallbackName) ?? fallbackName
            worktrees.append(.object([
                "path": .string(path),
                "head": currentHead.map(DaemonJSONValue.string) ?? .null,
                "branch": currentBranch.map(DaemonJSONValue.string) ?? .null,
                "label": .string(label)
            ]))
            currentPath = nil
            currentHead = nil
            currentBranch = nil
        }

        for rawLine in res.stdout.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            if line.isEmpty {
                flush()
            } else if line.hasPrefix("worktree ") {
                flush()
                currentPath = String(line.dropFirst("worktree ".count))
            } else if line.hasPrefix("HEAD ") {
                currentHead = String(line.dropFirst("HEAD ".count))
            } else if line.hasPrefix("branch refs/heads/") {
                currentBranch = String(line.dropFirst("branch refs/heads/".count))
            }
        }
        flush()

        return .object([
            "rootPath": .string(rootPath),
            "worktrees": .array(worktrees)
        ])
    }

    package func vcsCreateWorktree(
        workspaceID: String?,
        path: String,
        branch: String,
        baseRef: String? = nil,
        rootPathOverride: String? = nil
    ) async throws -> DaemonJSONValue {
        let rootPath = try resolveVCSRoot(workspaceID: workspaceID, rootPathOverride: rootPathOverride)
        var args = ["worktree", "add", "-b", branch, path]
        if let baseRef, !baseRef.isEmpty {
            args.append(baseRef)
        }
        let res = Self.runGit(in: rootPath, arguments: args)
        guard res.exitCode == 0 else {
            throw DaemonEngineError.vcsFailed(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let payload = try vcsListWorktrees(workspaceID: workspaceID, rootPathOverride: rootPath)
        _ = await eventHub.publish(
            topic: "workspace.git",
            workspaceId: resolvedWorkspaceID(workspaceID),
            payload: payload
        )
        return payload
    }

    // MARK: - Settings (GlobalSettingsFileStore + Unknown-Key Preservation)

    package func getSettings() -> DaemonJSONValue {
        var obj = daemonSettingsExtras
        obj["defaultExportFormat"] = .string(settingsSnapshot.defaultExportFormat)
        obj["autoApproveSafeReads"] = .bool(settingsSnapshot.autoApproveSafeReads)
        obj["backgroundDaemonMode"] = .bool(settingsSnapshot.backgroundDaemonMode)
        if let appearance = globalSettingsDocument.scalarPreferences?.ui?.appearanceMode {
            obj["appearanceMode"] = .string(appearance)
        }
        if let fontSize = globalSettingsDocument.scalarPreferences?.ui?.fontScaleBodySize {
            obj["fontScaleBodySize"] = .double(fontSize)
        }
        return .object(obj)
    }

    package func updateSettings(params: [String: DaemonJSONValue]) async -> DaemonJSONValue {
        let exportFmt = params["defaultExportFormat"]?.stringValue ?? settingsSnapshot.defaultExportFormat
        let safeReads = params["autoApproveSafeReads"]?.boolValue ?? settingsSnapshot.autoApproveSafeReads
        let bgMode = params["backgroundDaemonMode"]?.boolValue ?? settingsSnapshot.backgroundDaemonMode

        settingsSnapshot = DaemonSettingsSnapshot(
            defaultExportFormat: exportFmt == "markdown" ? "markdown" : "xml",
            autoApproveSafeReads: safeReads,
            backgroundDaemonMode: bgMode
        )

        // Preserve any extra/unknown keys provided in params alongside known fields.
        for (key, value) in params {
            daemonSettingsExtras[key] = value
        }
        daemonSettingsExtras["defaultExportFormat"] = .string(settingsSnapshot.defaultExportFormat)
        daemonSettingsExtras["autoApproveSafeReads"] = .bool(settingsSnapshot.autoApproveSafeReads)
        daemonSettingsExtras["backgroundDaemonMode"] = .bool(settingsSnapshot.backgroundDaemonMode)
        Self.persistDaemonSettingsExtras(daemonSettingsExtras, to: layout.daemonSettingsURL)

        // Persist typed updates through GlobalSettingsFileStore so unknown keys in
        // globalSettings.json are preserved via GlobalSettingsJSONPreservation.
        var doc = globalSettingsDocument
        var scalars = doc.scalarPreferences ?? GlobalScalarPreferences()
        var ui = scalars.ui ?? GlobalScalarPreferences.UISettings()
        if let appearance = params["appearanceMode"]?.stringValue {
            ui.appearanceMode = appearance
        }
        if case let .double(fontSize)? = params["fontScaleBodySize"] {
            ui.fontScaleBodySize = fontSize
        } else if let intSize = params["fontScaleBodySize"]?.intValue {
            ui.fontScaleBodySize = Double(intSize)
        }
        scalars.ui = ui
        doc.scalarPreferences = scalars
        doc.updatedAt = Date()
        do {
            try globalSettingsFileStore.save(doc)
            globalSettingsDocument = doc
        } catch {
            logger.warning("GlobalSettingsFileStore save failed", metadata: ["error": "\(error)"])
        }

        let payload = getSettings()
        _ = await eventHub.publish(topic: "settings.updated", payload: payload)
        return payload
    }

    // MARK: - Permissions (Fail-Closed AgentPermissionSecureStore)

    package func getAllPermissions() -> DaemonJSONValue {
        .object([
            "pi": .string(PiAgentToolPreferences.permissionLevel(store: preferenceStore, secureStore: permissionStore).rawValue),
            "antigravity": .string(AntigravityAgentToolPreferences.permissionLevel(store: preferenceStore, secureStore: permissionStore).rawValue),
            "codex": .string(permissionStore.codexPermissions().permissionLevel().rawValue),
            "claude": .string(permissionStore.claudePermissions().permissionLevel().rawValue),
            "opencode": .string(permissionStore.openCodePermissions().permissionLevel().rawValue),
            "cursor": .string(permissionStore.cursorPermissions().permissionLevel().rawValue),
            "grok-build": .string(permissionStore.grokBuildPermissions().permissionLevel().rawValue),
            "devin": .string(permissionStore.devinPermissions().permissionLevel().rawValue),
            "muse": .string(permissionStore.museCodePermissions().permissionLevel().rawValue),
            "subagent": .string(permissionStore.subagentPolicy().rawValue)
        ])
    }

    package func setProviderPermission(providerID: String, level: String) async throws -> DaemonJSONValue {
        let normalizedProvider = providerID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedLevel = level.trimmingCharacters(in: .whitespacesAndNewlines)

        let succeeded: Bool
        switch normalizedProvider {
        case "pi":
            guard let parsed = PiPermissionLevel(rawValue: normalizedLevel) else {
                throw DaemonEngineError.invalidParams("Invalid Pi permission level: \(level)")
            }
            PiAgentToolPreferences.setPermissionLevel(parsed, store: preferenceStore, secureStore: permissionStore)
            succeeded = true
        case "antigravity":
            guard let parsed = AntigravityPermissionLevel(rawValue: normalizedLevel) else {
                throw DaemonEngineError.invalidParams("Invalid Antigravity permission level: \(level)")
            }
            AntigravityAgentToolPreferences.setPermissionLevel(parsed, store: preferenceStore, secureStore: permissionStore)
            succeeded = true
        case "codex":
            guard let parsed = CodexPermissionLevel(rawValue: normalizedLevel) else {
                throw DaemonEngineError.invalidParams("Invalid Codex permission level: \(level)")
            }
            succeeded = permissionStore.setCodexPermissionLevel(parsed)
        case "claude":
            guard let parsed = ClaudePermissionLevel(rawValue: normalizedLevel) else {
                throw DaemonEngineError.invalidParams("Invalid Claude permission level: \(level)")
            }
            succeeded = permissionStore.setClaudePermissionLevel(parsed)
        case "opencode":
            guard let parsed = OpenCodePermissionLevel(rawValue: normalizedLevel) else {
                throw DaemonEngineError.invalidParams("Invalid OpenCode permission level: \(level)")
            }
            succeeded = permissionStore.setOpenCodePermissionLevel(parsed)
        case "cursor":
            guard let parsed = CursorPermissionLevel(rawValue: normalizedLevel) else {
                throw DaemonEngineError.invalidParams("Invalid Cursor permission level: \(level)")
            }
            succeeded = permissionStore.setCursorPermissionLevel(parsed)
        case "grok-build":
            guard let parsed = GrokBuildPermissionLevel(rawValue: normalizedLevel) else {
                throw DaemonEngineError.invalidParams("Invalid Grok Build permission level: \(level)")
            }
            succeeded = permissionStore.setGrokBuildPermissionLevel(parsed)
        case "devin":
            guard let parsed = DevinPermissionLevel(rawValue: normalizedLevel) else {
                throw DaemonEngineError.invalidParams("Invalid Devin permission level: \(level)")
            }
            succeeded = permissionStore.setDevinPermissionLevel(parsed)
        case "muse":
            guard let parsed = MuseCodePermissionLevel(rawValue: normalizedLevel) else {
                throw DaemonEngineError.invalidParams("Invalid Muse permission level: \(level)")
            }
            succeeded = permissionStore.setMuseCodePermissionLevel(parsed)
        case "subagent":
            guard let parsed = AgentSubagentPermissionPolicy(rawValue: normalizedLevel) else {
                throw DaemonEngineError.invalidParams("Invalid subagent permission policy: \(level)")
            }
            succeeded = permissionStore.updateSubagentPermissions { doc in
                doc.globalPolicyRaw = parsed.rawValue
            }
        default:
            throw DaemonEngineError.invalidParams("Unknown provider for permissions: \(providerID)")
        }

        guard succeeded else {
            throw DaemonEngineError.persistenceFailed("Failed persisting permission level for \(providerID).")
        }

        let permissions = getAllPermissions()
        _ = await eventHub.publish(topic: "providers.updated", payload: .object(["permissions": permissions]))
        return permissions
    }

    package func resetAllPermissions() async -> DaemonJSONValue {
        _ = permissionStore.resetAgentPermissionsToSafeDefaults()
        PiAgentToolPreferences.setPermissionLevel(.mcpOnly, store: preferenceStore, secureStore: permissionStore)
        AntigravityAgentToolPreferences.setPermissionLevel(.autoEdit, store: preferenceStore, secureStore: permissionStore)
        let permissions = getAllPermissions()
        _ = await eventHub.publish(topic: "providers.updated", payload: .object(["permissions": permissions]))
        return permissions
    }

    // MARK: - Credentials (Durable SecurePlainStringStoring — All 12 HTTP Providers)

    package func credentialStatuses(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [DaemonCredentialStatus] {
        Self.allCredentialSpecs.map { spec in
            for envKey in spec.envKeys {
                if let val = environment[envKey]?.trimmingCharacters(in: .whitespacesAndNewlines), !val.isEmpty {
                    return DaemonCredentialStatus(id: spec.id, label: spec.label, configured: true, source: "env")
                }
            }
            if let stored = try? secureStringStore.getPlainValue(
                for: spec.account,
                accessMode: .nonInteractive(reason: .backgroundAvailabilityCheck)
            ), !stored.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return DaemonCredentialStatus(id: spec.id, label: spec.label, configured: true, source: "keyring")
            }
            return DaemonCredentialStatus(id: spec.id, label: spec.label, configured: false, source: "none")
        }
    }

    package func resolveCredentialValue(
        providerID: String,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        guard let spec = Self.credentialSpecByID[providerID.lowercased()] else { return nil }
        for envKey in spec.envKeys {
            if let val = environment[envKey]?.trimmingCharacters(in: .whitespacesAndNewlines), !val.isEmpty {
                return val
            }
        }
        if let stored = try? secureStringStore.getPlainValue(
            for: spec.account,
            accessMode: .nonInteractive(reason: .backgroundAvailabilityCheck)
        ), !stored.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return stored
        }
        return nil
    }

    package func setCredential(id: String, value: String) async throws -> [DaemonCredentialStatus] {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let spec = Self.credentialSpecByID[id.lowercased()], !trimmed.isEmpty else {
            throw DaemonEngineError.invalidParams("Valid credential id and non-empty value required.")
        }
        do {
            try secureStringStore.savePlainValue(trimmed, for: spec.account, accessMode: .interactive)
        } catch {
            throw DaemonEngineError.persistenceFailed("Failed saving credential '\(id)': \(error.localizedDescription)")
        }
        let statuses = credentialStatuses()
        let encoded = (try? DaemonJSONValue.fromEncodable(statuses)) ?? .array([])
        _ = await eventHub.publish(topic: "providers.updated", payload: .object(["credentials": encoded]))
        return statuses
    }

    package func deleteCredential(id: String) async throws -> [DaemonCredentialStatus] {
        guard let spec = Self.credentialSpecByID[id.lowercased()] else {
            throw DaemonEngineError.invalidParams("Unknown credential id: \(id)")
        }
        do {
            try secureStringStore.deletePlainValue(for: spec.account, accessMode: .interactive)
        } catch {
            // Deleting an absent key is idempotent.
        }
        let statuses = credentialStatuses()
        let encoded = (try? DaemonJSONValue.fromEncodable(statuses)) ?? .array([])
        _ = await eventHub.publish(topic: "providers.updated", payload: .object(["credentials": encoded]))
        return statuses
    }

    // MARK: - Overseer Continuity (`OverseerContinuityStore`)

    package func listOverseerLinks() -> [DaemonOverseerLink] {
        overseerLinks.values
            .sorted { $0.id < $1.id }
            .map {
                DaemonOverseerLink(
                    id: $0.id,
                    overseerSessionId: $0.overseerSessionId,
                    targetSessionId: $0.targetSessionId,
                    active: $0.active
                )
            }
    }

    package func createOverseerLink(
        overseerSessionId: String,
        targetSessionId: String
    ) async throws -> DaemonOverseerLink {
        guard overseerSessionId != targetSessionId else {
            throw DaemonEngineError.invalidParams("overseerSessionId and targetSessionId must be distinct.")
        }
        let id = "link-\(UUID().uuidString.prefix(8).lowercased())"
        let record = DaemonOverseerRecord(
            id: id,
            overseerSessionId: overseerSessionId,
            targetSessionId: targetSessionId,
            active: true,
            snoozedUntilISO8601: nil,
            lastWakeISO8601: nil
        )
        overseerLinks[id] = record

        if let payloadData = try? JSONEncoder().encode(record) {
            let row = OverseerContinuityRow(
                kind: .link,
                id: id,
                ownerID: overseerSessionId,
                anchorID: targetSessionId,
                capabilities: ["observe"],
                payload: payloadData,
                terminal: false
            )
            _ = try? overseerStore.commit(
                operationID: UUID(),
                origin: "daemon",
                mutations: [.put(row, expectedRevision: nil)]
            )
        }

        let link = DaemonOverseerLink(
            id: record.id,
            overseerSessionId: record.overseerSessionId,
            targetSessionId: record.targetSessionId,
            active: record.active
        )
        if let encoded = try? DaemonJSONValue.fromEncodable(link) {
            _ = await eventHub.publish(topic: "overseer.event", sessionId: overseerSessionId, payload: encoded)
        }
        return link
    }

    package func revokeOverseerLink(linkId: String) async throws -> DaemonOverseerLink {
        guard var existing = overseerLinks[linkId] else {
            throw DaemonEngineError.linkNotFound(linkId)
        }
        existing.active = false
        overseerLinks[linkId] = existing

        if let payloadData = try? JSONEncoder().encode(existing) {
            let existingRows = (try? overseerStore.rows(kind: .link)) ?? []
            let expectedRev = existingRows.first(where: { $0.id == linkId })?.revision
            let row = OverseerContinuityRow(
                kind: .link,
                id: linkId,
                ownerID: existing.overseerSessionId,
                anchorID: existing.targetSessionId,
                capabilities: ["observe"],
                payload: payloadData,
                terminal: true
            )
            _ = try? overseerStore.commit(
                operationID: UUID(),
                origin: "daemon",
                mutations: [.put(row, expectedRevision: expectedRev)]
            )
        }

        let link = DaemonOverseerLink(
            id: existing.id,
            overseerSessionId: existing.overseerSessionId,
            targetSessionId: existing.targetSessionId,
            active: false
        )
        if let encoded = try? DaemonJSONValue.fromEncodable(link) {
            _ = await eventHub.publish(topic: "overseer.event", sessionId: existing.overseerSessionId, payload: encoded)
        }
        return link
    }

    package func snoozeOverseer(sessionId: String, durationSeconds: Double) async -> DaemonJSONValue {
        let clamped = max(0, durationSeconds)
        let until = Date().addingTimeInterval(clamped)
        overseerSnoozes[sessionId] = until
        let untilISO = ISO8601DateFormatter().string(from: until)
        for (key, var record) in overseerLinks where record.overseerSessionId == sessionId {
            record.snoozedUntilISO8601 = untilISO
            overseerLinks[key] = record
        }
        let payload = DaemonJSONValue.object([
            "sessionId": .string(sessionId),
            "snoozedUntilISO8601": .string(untilISO)
        ])
        _ = await eventHub.publish(topic: "overseer.event", sessionId: sessionId, payload: payload)
        return payload
    }

    package func wakeOverseerNow(sessionId: String) async -> DaemonJSONValue {
        overseerSnoozes.removeValue(forKey: sessionId)
        let nowISO = DaemonTimestamp.nowISO8601()
        for (key, var record) in overseerLinks where record.overseerSessionId == sessionId {
            record.snoozedUntilISO8601 = nil
            record.lastWakeISO8601 = nowISO
            overseerLinks[key] = record
        }
        let payload = DaemonJSONValue.object([
            "sessionId": .string(sessionId),
            "wokeAtISO8601": .string(nowISO)
        ])
        _ = await eventHub.publish(topic: "overseer.event", sessionId: sessionId, payload: payload)
        return payload
    }

    package func overseerStatus() -> DaemonJSONValue {
        let now = Date()
        let activeLinks = overseerLinks.values.filter(\.active)
        let snoozed = overseerSnoozes.filter { $0.value > now }.mapValues {
            DaemonJSONValue.string(ISO8601DateFormatter().string(from: $0))
        }
        let encodedLinks = (try? DaemonJSONValue.fromEncodable(listOverseerLinks())) ?? .array([])
        return .object([
            "activeLinkCount": .int(activeLinks.count),
            "links": encodedLinks,
            "snoozedSessions": .object(snoozed)
        ])
    }

    // MARK: - MCP Status & Tool Policy

    package func isMCPRunning() -> Bool {
        mcpRunning
    }

    package func mcpStatus(endpointDisplay: String) async -> DaemonJSONValue {
        let registeredPIDs = await pidRegistry.snapshot()
        let clients = registeredPIDs.map { reg in
            DaemonJSONValue.object([
                "pid": .int(Int(reg.pid.rawValue)),
                "clientName": .string(reg.clientName),
                "runId": reg.runID.map { .string($0.uuidString) } ?? .null
            ])
        }
        return .object([
            "running": .bool(mcpRunning),
            "endpoint": .string(endpointDisplay),
            "activeClientCount": .int(clients.count),
            "clients": .array(clients),
            "toolCount": .int(mcpToolPolicies.count)
        ])
    }

    package func setMCPRunning(_ running: Bool, endpointDisplay: String) async -> DaemonJSONValue {
        mcpRunning = running
        let status = await mcpStatus(endpointDisplay: endpointDisplay)
        _ = await eventHub.publish(topic: "mcp.status", payload: status)
        return status
    }

    package func listMCPTools() -> DaemonJSONValue {
        let tools = mcpToolPolicies.values.sorted { $0.name < $1.name }
        let encoded = (try? DaemonJSONValue.fromEncodable(tools)) ?? .array([])
        return .object(["tools": encoded])
    }

    package func setMCPToolPolicy(
        toolName: String,
        enabled: Bool?,
        policy: String?
    ) async throws -> DaemonJSONValue {
        guard var existing = mcpToolPolicies[toolName] else {
            throw DaemonEngineError.invalidParams("Unknown MCP tool: \(toolName)")
        }
        if let enabled {
            existing.enabled = enabled
        }
        if let policy {
            guard ["allow", "ask", "deny"].contains(policy) else {
                throw DaemonEngineError.invalidParams("Invalid tool policy: \(policy)")
            }
            existing.policy = policy
        }
        mcpToolPolicies[toolName] = existing
        let encoded = (try? DaemonJSONValue.fromEncodable(existing)) ?? .null
        _ = await eventHub.publish(topic: "mcp.status", payload: .object(["tool": encoded]))
        return encoded
    }

    // MARK: - Session Catalog & Sidecar Persistence

    package func persistSessionSidecarAndCatalog(
        detail: DaemonAgentSessionDetail,
        sessionUUID: UUID
    ) async {
        // 1. Write full JSON transcript sidecar atomically (`AgentSession-<UUID>.json`).
        let filename = "AgentSession-\(sessionUUID.uuidString).json"
        let sidecarURL = layout.sessionsDirectory.appendingPathComponent(filename, isDirectory: false)
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(detail)
            let tempURL = layout.sessionsDirectory.appendingPathComponent(".\(filename).\(UUID().uuidString).tmp")
            try data.write(to: tempURL, options: [])
            do {
                try PlatformFileIO.atomicRename(from: tempURL, to: sidecarURL)
            } catch {
                try? FileManager.default.removeItem(at: tempURL)
                throw error
            }
        } catch {
            logger.warning("Failed writing session sidecar", metadata: ["error": "\(error)"])
        }

        // 2. Commit workspace & session index metadata into `SessionCatalogStore`.
        guard let sessionCatalog else { return }
        let workspaceID = detail.summary.workspaceId
        let workspaceRecord = workspaceID.flatMap { workspaces[$0] }
        let wsUUID = workspaceRecord?.catalogUUID ?? Self.stableWorkspaceUUID(from: "default-daemon-workspace")
        let wsName = workspaceRecord?.name ?? "Default"
        let wsDir = workspaceRecord?.rootPaths.first.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? layout.stateDirectory

        for attempt in 0 ..< 2 {
            do {
                let existingWorkspace = try await sessionCatalog.workspace(id: wsUUID)
                var mutations: [SessionCatalogMutation] = []
                if existingWorkspace == nil {
                    mutations.append(
                        .workspace(
                            SessionCatalogWorkspace(id: wsUUID, name: wsName, directory: wsDir),
                            expected: .absent
                        )
                    )
                }
                let existingSession = try await sessionCatalog.session(id: sessionUUID)
                let expectedRev: SessionCatalogExpectedRevision = existingSession.map { .revision($0.revision) } ?? .absent
                let metaDict: [String: String] = [
                    "daemonSessionId": detail.summary.id,
                    "providerId": detail.summary.providerId,
                    "status": detail.summary.status,
                    "messageCount": "\(detail.summary.messageCount)"
                ]
                let metaData = (try? JSONEncoder().encode(metaDict)) ?? Data("{}".utf8)
                let catalogRecord = SessionCatalogRecord(
                    id: sessionUUID,
                    workspaceID: wsUUID,
                    filename: filename,
                    name: detail.summary.title,
                    activityAt: Date(),
                    metadata: metaData
                )
                mutations.append(.session(catalogRecord, expected: expectedRev))
                _ = try await sessionCatalog.commit(operationID: UUID(), mutations: mutations)
                return
            } catch SessionCatalogError.revisionConflict where attempt == 0 {
                continue
            } catch {
                logger.warning("SessionCatalogStore commit failed", metadata: ["error": "\(error)"])
                return
            }
        }
    }

    package func loadPersistedSessionSidecars() -> [(uuid: UUID, detail: DaemonAgentSessionDetail)] {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: layout.sessionsDirectory,
            includingPropertiesForKeys: nil
        ) else {
            return []
        }
        var results: [(UUID, DaemonAgentSessionDetail)] = []
        for url in entries where url.lastPathComponent.hasPrefix("AgentSession-") && url.pathExtension == "json" {
            let stem = url.deletingPathExtension().lastPathComponent
            let uuidRaw = String(stem.dropFirst("AgentSession-".count))
            guard let uuid = UUID(uuidString: uuidRaw),
                  let data = try? Data(contentsOf: url),
                  let detail = try? JSONDecoder().decode(DaemonAgentSessionDetail.self, from: data)
            else { continue }
            results.append((uuid, detail))
        }
        return results
    }

    // MARK: - Internal Helpers

    private func resolvedWorkspaceID(_ requested: String?) -> String? {
        if let requested, workspaces[requested] != nil {
            return requested
        }
        return activeWorkspaceID
    }

    package func resolveContainedFileURL(workspaceID: String?, rawPath: String) throws -> URL {
        let candidateURL: URL
        if PlatformPath.isAbsoluteNativePath(rawPath) {
            candidateURL = URL(fileURLWithPath: rawPath)
        } else if let id = resolvedWorkspaceID(workspaceID),
                  let ws = workspaces[id],
                  !ws.rootPaths.isEmpty
        {
            // Support multi-root prefix `<rootName>/<relPath>` as well as primary root relative path.
            if ws.rootPaths.count > 1,
               let slashIndex = rawPath.firstIndex(of: "/")
            {
                let prefix = String(rawPath[..<slashIndex])
                let remainder = String(rawPath[rawPath.index(after: slashIndex)...])
                if let matchedRoot = ws.rootPaths.first(where: { URL(fileURLWithPath: $0).lastPathComponent == prefix }) {
                    candidateURL = URL(fileURLWithPath: matchedRoot, isDirectory: true).appendingPathComponent(remainder)
                } else {
                    candidateURL = URL(fileURLWithPath: ws.rootPaths[0], isDirectory: true).appendingPathComponent(rawPath)
                }
            } else {
                candidateURL = URL(fileURLWithPath: ws.rootPaths[0], isDirectory: true).appendingPathComponent(rawPath)
            }
        } else {
            candidateURL = URL(fileURLWithPath: rawPath)
        }

        let resolvedURL = candidateURL.resolvingSymlinksInPath().standardizedFileURL
        guard isPathWithinRegisteredWorkspaces(resolvedURL.path) else {
            throw DaemonEngineError.accessDenied("Path is outside any open workspace root.")
        }
        return resolvedURL
    }

    private func isPathWithinRegisteredWorkspaces(_ canonicalPath: String) -> Bool {
        for ws in workspaces.values {
            for root in ws.rootPaths {
                let resolvedRoot = Self.canonicalizedPath(root)
                if canonicalPath == resolvedRoot
                    || canonicalPath.hasPrefix(resolvedRoot + "/")
                    || canonicalPath.hasPrefix(resolvedRoot + "\\")
                {
                    return true
                }
            }
        }
        return false
    }

    private func displayRelativePath(for resolvedURL: URL, in ws: DaemonWorkspaceRecord) -> String {
        let full = resolvedURL.path
        let multiRoot = ws.rootPaths.count > 1
        for root in ws.rootPaths {
            let resolvedRoot = Self.canonicalizedPath(root)
            let prefix = resolvedRoot.hasSuffix("/") ? resolvedRoot : resolvedRoot + "/"
            if full.hasPrefix(prefix) {
                let rel = String(full.dropFirst(prefix.count))
                return multiRoot ? "\(URL(fileURLWithPath: resolvedRoot).lastPathComponent)/\(rel)" : rel
            }
        }
        return resolvedURL.lastPathComponent
    }

    private func resolveVCSRoot(workspaceID: String?, rootPathOverride: String?) throws -> String {
        guard let id = resolvedWorkspaceID(workspaceID),
              let ws = workspaces[id],
              let primary = ws.rootPaths.first
        else {
            throw DaemonEngineError.noWorkspace
        }
        if let rootPathOverride, !rootPathOverride.isEmpty {
            let canonical = Self.canonicalizedPath(rootPathOverride)
            guard ws.rootPaths.contains(canonical) else {
                throw DaemonEngineError.accessDenied("Requested VCS root is not registered in workspace.")
            }
            return canonical
        }
        return primary
    }

    private func ensureWatcherStarted(forRoot rootPath: String, workspaceID: String) {
        guard directoryWatchers[rootPath] == nil else { return }
        let hub = eventHub
        if let watcher = PlatformDirectoryWatcher(rootPath: rootPath, onEvents: { events in
            let changedPaths = events.prefix(64).map(\.path)
            guard !changedPaths.isEmpty else { return }
            Task {
                await hub.publish(
                    topic: "workspace.fs",
                    workspaceId: workspaceID,
                    payload: .object([
                        "kind": .string("fs_change"),
                        "rootPath": .string(rootPath),
                        "paths": .array(changedPaths.map(DaemonJSONValue.string))
                    ])
                )
            }
        }) {
            directoryWatchers[rootPath] = watcher
        }
    }

    private func initializeCodeMapStatus(forRoot rootPath: String) {
        guard codeMapStatuses[rootPath] == nil else { return }
        codeMapStatuses[rootPath] = computeRootCodeMapStatus(rootPath: rootPath, paused: false)
    }

    private func computeRootCodeMapStatus(
        rootPath: String,
        paused: Bool,
        reindex: Bool = false
    ) -> DaemonCodeMapRootStatus {
        let entries = Self.enumerateRootTree(rootPath: rootPath, prefixWithRootName: false, maxEntries: 5000)
        let rootURL = URL(fileURLWithPath: rootPath, isDirectory: true)
        var totalSupported = 0
        var indexed = 0
        for entry in entries where !entry.isDirectory {
            let ext = URL(fileURLWithPath: entry.relativePath).pathExtension
            guard CodeMapSyntaxEngine.isSupportedFileExtension(ext) else { continue }
            totalSupported += 1
            let fileURL = rootURL.appendingPathComponent(entry.relativePath)
            if reindex {
                if extractCodeMapStructureSync(fileURL: fileURL, displayPath: entry.relativePath) != nil {
                    indexed += 1
                }
            } else if codeMapCache[fileURL.path] != nil {
                indexed += 1
            }
        }
        return DaemonCodeMapRootStatus(
            rootPath: rootPath,
            state: paused ? "paused" : "ready",
            indexedFiles: indexed,
            totalSupportedFiles: totalSupported,
            paused: paused,
            lastError: nil
        )
    }

    private func extractCodeMapStructureSync(
        fileURL: URL,
        displayPath: String
    ) -> DaemonCodeMapFileStructure? {
        if let cached = codeMapCache[fileURL.path] {
            return cached
        }
        guard let language = CodeMapSyntaxEngine.shared.language(forFileExtension: fileURL.pathExtension),
              let rawData = try? Data(contentsOf: fileURL),
              let decoded = decodeWorkspaceAutomaticV1(rawData)
        else {
            return nil
        }

        let digestBytes = PlatformCrypto.sha256(rawData)
        let snapshot = CodeMapCoreSourceSnapshot(
            rawByteCount: rawData.count,
            rawSHA256: CodeMapRawSourceDigest(bytes: digestBytes),
            decoderPolicy: .workspaceAutomaticV1,
            decodeResult: .decoded(
                CodeMapDecodedSource(
                    text: decoded.string,
                    detectedEncodingRawValue: decoded.encoding.rawValue
                )
            )
        )

        guard let outcome = try? CodeMapSyntaxArtifactBuilder.build(
            source: snapshot,
            language: language,
            syntaxEngine: CodeMapSyntaxEngine.shared
        ) else {
            return nil
        }

        let structure: DaemonCodeMapFileStructure
        switch outcome {
        case let .ready(artifact):
            let desc = artifact.apiDescription
            let tokens = TokenCalculationService.estimateTokens(for: desc)
            structure = DaemonCodeMapFileStructure(
                path: displayPath,
                language: language.rawValue,
                apiDescription: desc,
                definedTypeNames: artifact.definedTypeNames.sorted(),
                tokenCount: tokens
            )
        case .readyNoSymbols, .oversize, .parseFailed, .decodeFailed:
            return nil
        }

        codeMapCache[fileURL.path] = structure
        // Update indexed count on owning root status if tracked.
        for (root, var status) in codeMapStatuses where fileURL.path.hasPrefix(root) {
            status.indexedFiles = min(status.totalSupportedFiles, max(status.indexedFiles, codeMapCache.keys.filter { $0.hasPrefix(root) }.count))
            codeMapStatuses[root] = status
        }
        return structure
    }

    private func syncWorkspaceToCatalog(_ record: DaemonWorkspaceRecord) async {
        guard let sessionCatalog, let primaryRoot = record.rootPaths.first else { return }
        let dirURL = URL(fileURLWithPath: primaryRoot, isDirectory: true)
        do {
            let existing = try await sessionCatalog.workspace(id: record.catalogUUID)
            let expected: SessionCatalogExpectedRevision = existing.map { .revision($0.revision) } ?? .absent
            let ws = SessionCatalogWorkspace(
                id: record.catalogUUID,
                name: record.name,
                directory: dirURL
            )
            _ = try await sessionCatalog.commit(
                operationID: UUID(),
                mutations: [.workspace(ws, expected: expected)]
            )
        } catch {
            logger.warning("Failed syncing workspace to SessionCatalogStore", metadata: ["error": "\(error)"])
        }
    }

    private func persistWorkspace(_ record: DaemonWorkspaceRecord) {
        let fileURL = layout.workspacesDirectory.appendingPathComponent("\(record.id).json", isDirectory: false)
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(record)
            let tempURL = layout.workspacesDirectory.appendingPathComponent(".\(record.id).\(UUID().uuidString).tmp")
            try data.write(to: tempURL, options: [])
            do {
                try PlatformFileIO.atomicRename(from: tempURL, to: fileURL)
            } catch {
                try? FileManager.default.removeItem(at: tempURL)
                throw error
            }
        } catch {
            logger.warning("Failed persisting workspace record", metadata: ["error": "\(error)"])
        }
    }

    // MARK: - Static Utilities

    private static func summary(for record: DaemonWorkspaceRecord) -> DaemonWorkspaceSummary {
        DaemonWorkspaceSummary(
            id: record.id,
            name: record.name,
            rootPaths: record.rootPaths,
            selectedPaths: record.selectedPaths,
            promptLength: record.promptText.count
        )
    }

    package static func canonicalizedPath(_ path: String) -> String {
        PlatformPath.normalizeDriveLetter(
            URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        )
    }

    private static func stableWorkspaceUUID(from workspaceID: String) -> UUID {
        let digest = Array(PlatformCrypto.sha256(Data(("rpce-workspace|" + workspaceID).utf8)))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    private static func ensurePrivateDirectories(_ layout: StorageLayout) {
        let dirs = [
            layout.stateDirectory,
            layout.settingsFileURL.deletingLastPathComponent(),
            layout.sessionCatalogURL.deletingLastPathComponent(),
            layout.sessionsDirectory,
            layout.workspacesDirectory,
            layout.overseerDirectory,
            layout.providerPreferencesURL.deletingLastPathComponent(),
            layout.secureStoreFileURL.deletingLastPathComponent()
        ]
        for dir in dirs {
            #if os(Windows)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            #else
                try? FileManager.default.createDirectory(
                    at: dir,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
                try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            #endif
        }
    }

    private static func loadPersistedWorkspaces(from directory: URL) -> [DaemonWorkspaceRecord] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ) else {
            return []
        }
        return urls
            .filter { $0.pathExtension == "json" && !$0.lastPathComponent.hasPrefix(".") }
            .compactMap { url in
                guard let data = try? Data(contentsOf: url) else { return nil }
                return try? JSONDecoder().decode(DaemonWorkspaceRecord.self, from: data)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func loadDaemonSettingsExtras(from url: URL) -> [String: DaemonJSONValue] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: DaemonJSONValue].self, from: data)
        else {
            return [:]
        }
        return decoded
    }

    private static func persistDaemonSettingsExtras(_ extras: [String: DaemonJSONValue], to url: URL) {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(extras)
            let parent = url.deletingLastPathComponent()
            let tempURL = parent.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
            try data.write(to: tempURL, options: [])
            do {
                try PlatformFileIO.atomicRename(from: tempURL, to: url)
            } catch {
                try? FileManager.default.removeItem(at: tempURL)
                throw error
            }
        } catch {
            // Non-fatal fallback; GlobalSettingsFileStore remains authoritative.
        }
    }

    private static func projectSettingsSnapshot(from extras: [String: DaemonJSONValue]) -> DaemonSettingsSnapshot {
        let fmt = extras["defaultExportFormat"]?.stringValue == "markdown" ? "markdown" : "xml"
        let safeReads = extras["autoApproveSafeReads"]?.boolValue ?? true
        let bgMode = extras["backgroundDaemonMode"]?.boolValue ?? false
        return DaemonSettingsSnapshot(
            defaultExportFormat: fmt,
            autoApproveSafeReads: safeReads,
            backgroundDaemonMode: bgMode
        )
    }

    private static func compileRootIgnoreRules(at rootURL: URL) -> [CompiledIgnoreRules] {
        var layers: [CompiledIgnoreRules] = []
        for filename in [".gitignore", ".repoignore", ".cursorignore"] {
            let fileURL = rootURL.appendingPathComponent(filename, isDirectory: false)
            if let text = try? String(contentsOf: fileURL, encoding: .utf8), !text.isEmpty {
                layers.append(GitignoreCompiler.compile(content: text, directoryPath: ""))
            }
        }
        return layers
    }

    private static func isIgnored(
        relativePath: String,
        isDirectory: Bool,
        layers: [CompiledIgnoreRules]
    ) -> Bool {
        guard !layers.isEmpty else { return false }
        let components = relativePath.split(separator: "/")
        for layer in layers {
            switch layer.outcome(for: components, isDirectory: isDirectory) {
            case .ignore:
                return true
            case .allow:
                return false
            case .noMatch:
                continue
            }
        }
        return false
    }

    private static func enumerateRootTree(
        rootPath: String,
        prefixWithRootName: Bool,
        maxEntries: Int
    ) -> [DaemonTreeEntry] {
        let rootURL = URL(fileURLWithPath: rootPath, isDirectory: true).resolvingSymlinksInPath().standardizedFileURL
        let rootPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        let rootName = rootURL.lastPathComponent
        let ignoreLayers = compileRootIgnoreRules(at: rootURL)

        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .isSymbolicLinkKey],
            options: [.skipsPackageDescendants]
        ) else {
            return []
        }

        var entries: [DaemonTreeEntry] = []
        while let item = enumerator.nextObject() as? URL {
            let name = item.lastPathComponent
            let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .isSymbolicLinkKey])
            let isDir = values?.isDirectory ?? false
            if isDir, defaultIgnoredDirectoryNames.contains(name) {
                enumerator.skipDescendants()
                continue
            }
            let fullPath = item.resolvingSymlinksInPath().standardizedFileURL.path
            guard fullPath.hasPrefix(rootPrefix) else {
                if isDir { enumerator.skipDescendants() }
                continue
            }
            let relative = String(fullPath.dropFirst(rootPrefix.count))
            if isIgnored(relativePath: relative, isDirectory: isDir, layers: ignoreLayers) {
                if isDir { enumerator.skipDescendants() }
                continue
            }
            let displayPath = prefixWithRootName ? "\(rootName)/\(relative)" : relative
            let sizeBytes = isDir ? 0 : (values?.fileSize ?? 0)
            let estTokens = isDir ? 0 : TokenCalculationService.estimateTokens(utf8ByteCount: max(0, sizeBytes))
            entries.append(
                DaemonTreeEntry(
                    relativePath: displayPath,
                    name: name,
                    isDirectory: isDir,
                    sizeBytes: sizeBytes,
                    estimatedTokens: estTokens
                )
            )
            if entries.count >= maxEntries { break }
        }
        return entries
    }

    private static func extractSlicesText(from content: String, slices: [DaemonLineSlice]) -> String {
        guard !slices.isEmpty else { return content }
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
        var blocks: [String] = []
        for slice in slices {
            let startIdx = max(0, slice.startLine - 1)
            guard startIdx < lines.count else { continue }
            let endIdx = min(lines.count - 1, max(startIdx, slice.endLine - 1))
            let body = lines[startIdx ... endIdx].joined(separator: "\n")
            blocks.append("// Lines \(startIdx + 1)-\(endIdx + 1)\n\(body)")
        }
        return blocks.joined(separator: "\n...\n")
    }

    private static func globToRegex(_ glob: String) -> String {
        var regex = "^"
        var index = glob.startIndex
        while index < glob.endIndex {
            let ch = glob[index]
            let next = glob.index(after: index)
            if ch == "*" {
                if next < glob.endIndex, glob[next] == "*" {
                    regex += ".*"
                    index = glob.index(after: next)
                    continue
                }
                regex += "[^/]*"
            } else if ch == "?" {
                regex += "[^/]"
            } else if ".+^$()[]{}|\\".contains(ch) {
                regex += "\\\(ch)"
            } else {
                regex.append(ch)
            }
            index = next
        }
        regex += "$"
        return regex
    }

    private struct GitCommandResult {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    private static func runGit(in directory: String, arguments: [String]) -> GitCommandResult {
        #if os(Windows)
            let gitName = "git.exe"
            let fallbackPath = #"C:\Program Files\Git\cmd\git.exe"#
        #else
            let gitName = "git"
            let fallbackPath = "/usr/bin/git"
        #endif
        let resolved = CommandPathResolver.resolve(
            gitName,
            environment: ProcessInfo.processInfo.environment,
            additionalPaths: ["/usr/bin", "/usr/local/bin", "/opt/homebrew/bin"],
            preferredBasenames: [gitName],
            shellLookupMode: .disabled
        )
        let executablePath = CommandPathResolver.launchability(of: resolved) == .launchable
            ? resolved
            : fallbackPath

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = ["-C", directory] + arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        do {
            try process.run()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return GitCommandResult(
                exitCode: process.terminationStatus,
                stdout: String(decoding: outData, as: UTF8.self),
                stderr: String(decoding: errData, as: UTF8.self)
            )
        } catch {
            return GitCommandResult(exitCode: -1, stdout: "", stderr: error.localizedDescription)
        }
    }
}
