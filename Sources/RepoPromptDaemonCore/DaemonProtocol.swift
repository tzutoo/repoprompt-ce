import Foundation

public enum DaemonProtocolConstants {
    public static let protocolVersion = 1
    public static let minimumCompatibleProtocolVersion = 1
    public static let maxFrameBytes = 16 * 1024 * 1024
}

public struct DaemonRPCRequest: Codable, Sendable, Equatable {
    public let id: String
    public let method: String
    public let token: String?
    public let params: [String: DaemonJSONValue]?

    public init(
        id: String = UUID().uuidString,
        method: String,
        token: String? = nil,
        params: [String: DaemonJSONValue]? = nil
    ) {
        self.id = id
        self.method = method
        self.token = token
        self.params = params
    }
}

public struct DaemonRPCError: Codable, Sendable, Equatable {
    public let code: String
    public let message: String

    public init(code: String, message: String) {
        self.code = code
        self.message = message
    }
}

public struct DaemonRPCResponse: Codable, Sendable, Equatable {
    public let id: String
    public let ok: Bool
    public let result: DaemonJSONValue?
    public let error: DaemonRPCError?

    public init(id: String, ok: Bool, result: DaemonJSONValue? = nil, error: DaemonRPCError? = nil) {
        self.id = id
        self.ok = ok
        self.result = result
        self.error = error
    }

    public static func success(id: String, result: DaemonJSONValue) -> DaemonRPCResponse {
        DaemonRPCResponse(id: id, ok: true, result: result, error: nil)
    }

    public static func failure(id: String, code: String, message: String) -> DaemonRPCResponse {
        DaemonRPCResponse(id: id, ok: false, result: nil, error: DaemonRPCError(code: code, message: message))
    }
}

public enum DaemonJSONValue: Codable, Sendable, Equatable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([DaemonJSONValue])
    case object([String: DaemonJSONValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? container.decode(Int.self) {
            self = .int(i)
        } else if let d = try? container.decode(Double.self) {
            self = .double(d)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let a = try? container.decode([DaemonJSONValue].self) {
            self = .array(a)
        } else if let o = try? container.decode([String: DaemonJSONValue].self) {
            self = .object(o)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported DaemonJSONValue")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case let .bool(b): try container.encode(b)
        case let .int(i): try container.encode(i)
        case let .double(d): try container.encode(d)
        case let .string(s): try container.encode(s)
        case let .array(a): try container.encode(a)
        case let .object(o): try container.encode(o)
        }
    }

    public var stringValue: String? {
        if case let .string(v) = self { return v }
        return nil
    }

    public var intValue: Int? {
        if case let .int(v) = self { return v }
        return nil
    }

    public var boolValue: Bool? {
        if case let .bool(v) = self { return v }
        return nil
    }

    public var arrayValue: [DaemonJSONValue]? {
        if case let .array(v) = self { return v }
        return nil
    }

    public var objectValue: [String: DaemonJSONValue]? {
        if case let .object(v) = self { return v }
        return nil
    }

    public static func fromEncodable(_ value: some Encodable) throws -> DaemonJSONValue {
        let data = try JSONEncoder().encode(value)
        return try JSONDecoder().decode(DaemonJSONValue.self, from: data)
    }

    public func decode<T: Decodable>(_ type: T.Type) throws -> T {
        let data = try JSONEncoder().encode(self)
        return try JSONDecoder().decode(type, from: data)
    }
}

public struct DaemonProviderModelDescriptor: Codable, Sendable, Equatable {
    public let id: String
    public let displayName: String
    public let description: String?
    public let isDefault: Bool
    public let supportsImages: Bool
    public let thinkingLevels: [String]
    public let contextWindow: Int?

    public init(
        id: String,
        displayName: String,
        description: String? = nil,
        isDefault: Bool = false,
        supportsImages: Bool = false,
        thinkingLevels: [String] = [],
        contextWindow: Int? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.description = description
        self.isDefault = isDefault
        self.supportsImages = supportsImages
        self.thinkingLevels = thinkingLevels
        self.contextWindow = contextWindow
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case displayName
        case description
        case isDefault
        case supportsImages
        case thinkingLevels
        case contextWindow
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        displayName = try container.decode(String.self, forKey: .displayName)
        description = try container.decodeIfPresent(String.self, forKey: .description)
        isDefault = try container.decodeIfPresent(Bool.self, forKey: .isDefault) ?? false
        supportsImages = try container.decodeIfPresent(Bool.self, forKey: .supportsImages) ?? false
        thinkingLevels = try container.decodeIfPresent([String].self, forKey: .thinkingLevels) ?? []
        contextWindow = try container.decodeIfPresent(Int.self, forKey: .contextWindow)
    }
}

public struct DaemonProviderDescriptor: Codable, Sendable, Equatable {
    public let id: String
    public let displayName: String
    public let kind: String
    public let available: Bool
    public let executablePath: String?
    public let permissionLevel: String?
    public let supportsImages: Bool
    public let supportsThinkingLevel: Bool
    public let supportsSteer: Bool
    public let supportsCompact: Bool
    public let models: [DaemonProviderModelDescriptor]
    public let statusDetail: String?

    public init(
        id: String,
        displayName: String,
        kind: String,
        available: Bool,
        executablePath: String? = nil,
        permissionLevel: String? = nil,
        supportsImages: Bool = false,
        supportsThinkingLevel: Bool = false,
        supportsSteer: Bool = false,
        supportsCompact: Bool = false,
        models: [DaemonProviderModelDescriptor] = [],
        statusDetail: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.kind = kind
        self.available = available
        self.executablePath = executablePath
        self.permissionLevel = permissionLevel
        self.supportsImages = supportsImages
        self.supportsThinkingLevel = supportsThinkingLevel
        self.supportsSteer = supportsSteer
        self.supportsCompact = supportsCompact
        self.models = models
        self.statusDetail = statusDetail
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case displayName
        case kind
        case available
        case executablePath
        case permissionLevel
        case supportsImages
        case supportsThinkingLevel
        case supportsSteer
        case supportsCompact
        case models
        case statusDetail
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        displayName = try container.decode(String.self, forKey: .displayName)
        kind = try container.decode(String.self, forKey: .kind)
        available = try container.decode(Bool.self, forKey: .available)
        executablePath = try container.decodeIfPresent(String.self, forKey: .executablePath)
        permissionLevel = try container.decodeIfPresent(String.self, forKey: .permissionLevel)
        supportsImages = try container.decodeIfPresent(Bool.self, forKey: .supportsImages) ?? false
        supportsThinkingLevel = try container.decodeIfPresent(Bool.self, forKey: .supportsThinkingLevel) ?? false
        supportsSteer = try container.decodeIfPresent(Bool.self, forKey: .supportsSteer) ?? false
        supportsCompact = try container.decodeIfPresent(Bool.self, forKey: .supportsCompact) ?? false
        models = try container.decodeIfPresent([DaemonProviderModelDescriptor].self, forKey: .models) ?? []
        statusDetail = try container.decodeIfPresent(String.self, forKey: .statusDetail)
    }
}

public struct DaemonHelloResponse: Codable, Sendable, Equatable {
    public let protocolVersion: Int
    public let daemonBuildVersion: String
    public let pid: Int32
    public let profile: String
    public let platform: String
    public let activeRunCount: Int
    public let capabilities: [String]
    public let providers: [DaemonProviderDescriptor]

    public init(
        protocolVersion: Int,
        daemonBuildVersion: String,
        pid: Int32,
        profile: String,
        platform: String,
        activeRunCount: Int,
        capabilities: [String],
        providers: [DaemonProviderDescriptor]
    ) {
        self.protocolVersion = protocolVersion
        self.daemonBuildVersion = daemonBuildVersion
        self.pid = pid
        self.profile = profile
        self.platform = platform
        self.activeRunCount = activeRunCount
        self.capabilities = capabilities
        self.providers = providers
    }
}

public enum DaemonUpgradeDecision: Sendable, Equatable {
    case compatibleReuse
    case restartForUpgrade
    case deferUpgradeActiveRuns(activeRunCount: Int)
    case incompatibleProtocol(clientVersion: Int, daemonVersion: Int)
}

/// Evaluates whether a connecting client (e.g. an updated `Apps/RepoPromptDesktop` or CLI)
/// should reuse the running daemon, trigger `daemon.restart_for_upgrade`, defer while runs are
/// active, or prompt for a restart due to wire incompatibility.
public enum DaemonUpgradePolicy {
    public static func evaluate(
        hello: DaemonHelloResponse,
        expectedBuildVersion: String,
        clientProtocolVersion: Int = DaemonProtocolConstants.protocolVersion,
        minimumCompatibleProtocolVersion: Int = DaemonProtocolConstants.minimumCompatibleProtocolVersion
    ) -> DaemonUpgradeDecision {
        if hello.protocolVersion < minimumCompatibleProtocolVersion || hello.protocolVersion > clientProtocolVersion {
            return .incompatibleProtocol(
                clientVersion: clientProtocolVersion,
                daemonVersion: hello.protocolVersion
            )
        }
        if hello.daemonBuildVersion == expectedBuildVersion {
            return .compatibleReuse
        }
        if hello.activeRunCount == 0 {
            return .restartForUpgrade
        }
        return .deferUpgradeActiveRuns(activeRunCount: hello.activeRunCount)
    }
}

public struct DaemonRestartResponse: Codable, Sendable, Equatable {
    public let accepted: Bool
    public let reason: String?
    public let activeRunCount: Int
    public let walCheckpointed: Bool

    public init(accepted: Bool, reason: String?, activeRunCount: Int, walCheckpointed: Bool) {
        self.accepted = accepted
        self.reason = reason
        self.activeRunCount = activeRunCount
        self.walCheckpointed = walCheckpointed
    }
}

public struct DaemonWorkspaceSummary: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let rootPaths: [String]
    public let selectedPaths: [String]
    public let promptLength: Int

    public init(id: String, name: String, rootPaths: [String], selectedPaths: [String], promptLength: Int) {
        self.id = id
        self.name = name
        self.rootPaths = rootPaths
        self.selectedPaths = selectedPaths
        self.promptLength = promptLength
    }
}

public struct DaemonTreeEntry: Codable, Sendable, Equatable {
    public let relativePath: String
    public let name: String
    public let isDirectory: Bool
    public let sizeBytes: Int
    public let estimatedTokens: Int

    public init(relativePath: String, name: String, isDirectory: Bool, sizeBytes: Int, estimatedTokens: Int) {
        self.relativePath = relativePath
        self.name = name
        self.isDirectory = isDirectory
        self.sizeBytes = sizeBytes
        self.estimatedTokens = estimatedTokens
    }
}

public struct DaemonSearchMatch: Codable, Sendable, Equatable {
    public let relativePath: String
    public let lineNumber: Int?
    public let preview: String

    public init(relativePath: String, lineNumber: Int?, preview: String) {
        self.relativePath = relativePath
        self.lineNumber = lineNumber
        self.preview = preview
    }
}

public struct DaemonPromptExportResponse: Codable, Sendable, Equatable {
    public let format: String
    public let selectedFileCount: Int
    public let totalEstimatedTokens: Int
    public let renderedText: String

    public init(format: String, selectedFileCount: Int, totalEstimatedTokens: Int, renderedText: String) {
        self.format = format
        self.selectedFileCount = selectedFileCount
        self.totalEstimatedTokens = totalEstimatedTokens
        self.renderedText = renderedText
    }
}

public struct DaemonVCSStatusEntry: Codable, Sendable, Equatable {
    public let status: String
    public let path: String

    public init(status: String, path: String) {
        self.status = status
        self.path = path
    }
}

public struct DaemonVCSStatusResponse: Codable, Sendable, Equatable {
    public let isGitRepo: Bool
    public let branch: String?
    public let clean: Bool
    public let entries: [DaemonVCSStatusEntry]

    public init(isGitRepo: Bool, branch: String?, clean: Bool, entries: [DaemonVCSStatusEntry]) {
        self.isGitRepo = isGitRepo
        self.branch = branch
        self.clean = clean
        self.entries = entries
    }
}

public struct DaemonAgentTranscriptEntry: Codable, Sendable, Equatable {
    public let id: String
    public let role: String
    public let text: String
    public let timestampISO8601: String

    public init(id: String, role: String, text: String, timestampISO8601: String) {
        self.id = id
        self.role = role
        self.text = text
        self.timestampISO8601 = timestampISO8601
    }
}

public struct DaemonAgentSessionSummary: Codable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let providerId: String
    public let workspaceId: String?
    public let status: String
    public let messageCount: Int

    public init(
        id: String,
        title: String,
        providerId: String,
        workspaceId: String?,
        status: String,
        messageCount: Int
    ) {
        self.id = id
        self.title = title
        self.providerId = providerId
        self.workspaceId = workspaceId
        self.status = status
        self.messageCount = messageCount
    }
}

public struct DaemonAgentSessionDetail: Codable, Sendable, Equatable {
    public let summary: DaemonAgentSessionSummary
    public let messages: [DaemonAgentTranscriptEntry]

    public init(summary: DaemonAgentSessionSummary, messages: [DaemonAgentTranscriptEntry]) {
        self.summary = summary
        self.messages = messages
    }
}

public struct DaemonOverseerLink: Codable, Sendable, Equatable {
    public let id: String
    public let overseerSessionId: String
    public let targetSessionId: String
    public let active: Bool

    public init(id: String, overseerSessionId: String, targetSessionId: String, active: Bool) {
        self.id = id
        self.overseerSessionId = overseerSessionId
        self.targetSessionId = targetSessionId
        self.active = active
    }
}

public struct DaemonCredentialStatus: Codable, Sendable, Equatable {
    public let id: String
    public let label: String
    public let configured: Bool
    public let source: String

    public init(id: String, label: String, configured: Bool, source: String) {
        self.id = id
        self.label = label
        self.configured = configured
        self.source = source
    }
}

public struct DaemonSettingsSnapshot: Codable, Sendable, Equatable {
    public let defaultExportFormat: String
    public let autoApproveSafeReads: Bool
    public let backgroundDaemonMode: Bool

    public init(
        defaultExportFormat: String = "xml",
        autoApproveSafeReads: Bool = true,
        backgroundDaemonMode: Bool = false
    ) {
        self.defaultExportFormat = defaultExportFormat
        self.autoApproveSafeReads = autoApproveSafeReads
        self.backgroundDaemonMode = backgroundDaemonMode
    }
}
