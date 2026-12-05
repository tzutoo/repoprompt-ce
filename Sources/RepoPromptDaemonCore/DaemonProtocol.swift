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

public struct DaemonProviderDescriptor: Codable, Sendable, Equatable {
    public let id: String
    public let displayName: String
    public let kind: String
    public let available: Bool

    public init(id: String, displayName: String, kind: String, available: Bool) {
        self.id = id
        self.displayName = displayName
        self.kind = kind
        self.available = available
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
