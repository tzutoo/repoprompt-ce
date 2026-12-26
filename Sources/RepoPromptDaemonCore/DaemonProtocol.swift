import Foundation

public enum DaemonProtocolConstants {
    public static let protocolVersion = 2
    public static let minimumCompatibleProtocolVersion = 1
    public static let maxFrameBytes = 16 * 1024 * 1024
    public static let defaultEventRingCapacity = 512
    public static let defaultSubscriberQueueCapacity = 256
    public static let defaultMaxInFlightOrdinaryRPCs = 32
}

public enum DaemonTimestamp {
    public static func nowISO8601() -> String {
        ISO8601DateFormatter().string(from: Date())
    }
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

public struct DaemonEventFrame: Codable, Sendable, Equatable {
    public let seq: UInt64
    public let topic: String
    public let sessionId: String?
    public let workspaceId: String?
    public let timestampISO8601: String
    public let payload: DaemonJSONValue

    public init(
        seq: UInt64,
        topic: String,
        sessionId: String? = nil,
        workspaceId: String? = nil,
        timestampISO8601: String = DaemonTimestamp.nowISO8601(),
        payload: DaemonJSONValue
    ) {
        self.seq = seq
        self.topic = topic
        self.sessionId = sessionId
        self.workspaceId = workspaceId
        self.timestampISO8601 = timestampISO8601
        self.payload = payload
    }
}

public struct DaemonInteractionRequestFrame: Codable, Sendable, Equatable {
    public let interactionId: String
    public let seq: UInt64
    public let kind: String
    public let sessionId: String?
    public let timeoutSeconds: Double?
    public let payload: DaemonJSONValue

    public init(
        interactionId: String = UUID().uuidString,
        seq: UInt64,
        kind: String,
        sessionId: String? = nil,
        timeoutSeconds: Double? = nil,
        payload: DaemonJSONValue
    ) {
        self.interactionId = interactionId
        self.seq = seq
        self.kind = kind
        self.sessionId = sessionId
        self.timeoutSeconds = timeoutSeconds
        self.payload = payload
    }
}

public struct DaemonInteractionResponseFrame: Codable, Sendable, Equatable {
    public let interactionId: String
    public let decision: DaemonJSONValue

    public init(interactionId: String, decision: DaemonJSONValue) {
        self.interactionId = interactionId
        self.decision = decision
    }
}

public struct DaemonInteractionResponseAck: Codable, Sendable, Equatable {
    public let interactionId: String
    public let accepted: Bool
    public let reason: String?

    public init(interactionId: String, accepted: Bool, reason: String? = nil) {
        self.interactionId = interactionId
        self.accepted = accepted
        self.reason = reason
    }
}

public struct DaemonEventsSubscribeParams: Codable, Sendable, Equatable {
    public let lastSeenSeq: UInt64?
    public let topics: [String]?
    public let daemonInstanceId: String?

    public init(
        lastSeenSeq: UInt64? = nil,
        topics: [String]? = nil,
        daemonInstanceId: String? = nil
    ) {
        self.lastSeenSeq = lastSeenSeq
        self.topics = topics
        self.daemonInstanceId = daemonInstanceId
    }
}

public struct DaemonEventsSubscribeResponse: Codable, Sendable, Equatable {
    public let subscribed: Bool
    public let currentSeq: UInt64
    public let oldestBufferedSeq: UInt64?
    public let replayedCount: Int
    public let snapshotRequired: Bool
    public let snapshotReason: String?
    public let daemonInstanceId: String

    public init(
        subscribed: Bool = true,
        currentSeq: UInt64,
        oldestBufferedSeq: UInt64?,
        replayedCount: Int,
        snapshotRequired: Bool,
        snapshotReason: String? = nil,
        daemonInstanceId: String
    ) {
        self.subscribed = subscribed
        self.currentSeq = currentSeq
        self.oldestBufferedSeq = oldestBufferedSeq
        self.replayedCount = replayedCount
        self.snapshotRequired = snapshotRequired
        self.snapshotReason = snapshotReason
        self.daemonInstanceId = daemonInstanceId
    }
}

/// Flat-tagged multiplexed duplex NDJSON v2 wire envelope.
///
/// Encodes and decodes a flat top-level `"type"` discriminator matching Rust `#[serde(tag = "type")]`.
/// When decoding an inbound frame with no `"type"` key, defaults to `"request"` so stateless v1 CLI
/// clients remain wire-compatible.
public enum DaemonWireFrame: Codable, Sendable, Equatable {
    case request(DaemonRPCRequest)
    case response(DaemonRPCResponse)
    case event(DaemonEventFrame)
    case interactionRequest(DaemonInteractionRequestFrame)
    case interactionResponse(DaemonInteractionResponseFrame)

    private enum TypeCodingKey: String, CodingKey {
        case type
    }

    private enum FrameCodingKeys: String, CodingKey {
        case type
        case id
        case method
        case token
        case params
        case ok
        case result
        case error
        case seq
        case topic
        case sessionId
        case workspaceId
        case timestampISO8601
        case payload
        case interactionId
        case kind
        case timeoutSeconds
        case decision
    }

    public init(from decoder: Decoder) throws {
        let typeContainer = try decoder.container(keyedBy: TypeCodingKey.self)
        let frameType = try typeContainer.decodeIfPresent(String.self, forKey: .type) ?? "request"
        switch frameType {
        case "request":
            self = try .request(DaemonRPCRequest(from: decoder))
        case "response":
            self = try .response(DaemonRPCResponse(from: decoder))
        case "event":
            self = try .event(DaemonEventFrame(from: decoder))
        case "interaction_request":
            self = try .interactionRequest(DaemonInteractionRequestFrame(from: decoder))
        case "interaction_response":
            self = try .interactionResponse(DaemonInteractionResponseFrame(from: decoder))
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type,
                in: typeContainer,
                debugDescription: "Unknown DaemonWireFrame type: \(frameType)"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: FrameCodingKeys.self)
        switch self {
        case let .request(req):
            try container.encode("request", forKey: .type)
            try container.encode(req.id, forKey: .id)
            try container.encode(req.method, forKey: .method)
            try container.encodeIfPresent(req.token, forKey: .token)
            try container.encodeIfPresent(req.params, forKey: .params)
        case let .response(resp):
            try container.encode("response", forKey: .type)
            try container.encode(resp.id, forKey: .id)
            try container.encode(resp.ok, forKey: .ok)
            try container.encodeIfPresent(resp.result, forKey: .result)
            try container.encodeIfPresent(resp.error, forKey: .error)
        case let .event(event):
            try container.encode("event", forKey: .type)
            try container.encode(event.seq, forKey: .seq)
            try container.encode(event.topic, forKey: .topic)
            try container.encodeIfPresent(event.sessionId, forKey: .sessionId)
            try container.encodeIfPresent(event.workspaceId, forKey: .workspaceId)
            try container.encode(event.timestampISO8601, forKey: .timestampISO8601)
            try container.encode(event.payload, forKey: .payload)
        case let .interactionRequest(req):
            try container.encode("interaction_request", forKey: .type)
            try container.encode(req.interactionId, forKey: .interactionId)
            try container.encode(req.seq, forKey: .seq)
            try container.encode(req.kind, forKey: .kind)
            try container.encodeIfPresent(req.sessionId, forKey: .sessionId)
            try container.encodeIfPresent(req.timeoutSeconds, forKey: .timeoutSeconds)
            try container.encode(req.payload, forKey: .payload)
        case let .interactionResponse(resp):
            try container.encode("interaction_response", forKey: .type)
            try container.encode(resp.interactionId, forKey: .interactionId)
            try container.encode(resp.decision, forKey: .decision)
        }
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
    public let daemonInstanceId: String?

    public init(
        protocolVersion: Int,
        daemonBuildVersion: String,
        pid: Int32,
        profile: String,
        platform: String,
        activeRunCount: Int,
        capabilities: [String],
        providers: [DaemonProviderDescriptor],
        daemonInstanceId: String? = nil
    ) {
        self.protocolVersion = protocolVersion
        self.daemonBuildVersion = daemonBuildVersion
        self.pid = pid
        self.profile = profile
        self.platform = platform
        self.activeRunCount = activeRunCount
        self.capabilities = capabilities
        self.providers = providers
        self.daemonInstanceId = daemonInstanceId
    }

    private enum CodingKeys: String, CodingKey {
        case protocolVersion
        case daemonBuildVersion
        case pid
        case profile
        case platform
        case activeRunCount
        case capabilities
        case providers
        case daemonInstanceId
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        protocolVersion = try container.decode(Int.self, forKey: .protocolVersion)
        daemonBuildVersion = try container.decode(String.self, forKey: .daemonBuildVersion)
        pid = try container.decode(Int32.self, forKey: .pid)
        profile = try container.decode(String.self, forKey: .profile)
        platform = try container.decode(String.self, forKey: .platform)
        activeRunCount = try container.decode(Int.self, forKey: .activeRunCount)
        capabilities = try container.decode([String].self, forKey: .capabilities)
        providers = try container.decode([DaemonProviderDescriptor].self, forKey: .providers)
        daemonInstanceId = try container.decodeIfPresent(String.self, forKey: .daemonInstanceId)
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
