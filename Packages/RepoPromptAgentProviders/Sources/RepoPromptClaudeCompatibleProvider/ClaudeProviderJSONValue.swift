#if canImport(CoreFoundation)
    import CoreFoundation
#endif
import Foundation

enum ClaudeProviderJSONBool {
    static func boolValue(_ value: Any) -> Bool? {
        // Windows has no Bool -> NSNumber bridging: a Swift Bool stored in
        // `Any` by the DTO path fails the NSNumber cast there, while numeric
        // NSNumber(0/1) must never be accepted as a boolean on any platform.
        guard let number = value as? NSNumber else {
            return value as? Bool
        }
        return isBoolean(number) ? number.boolValue : nil
    }

    static func isBoolean(_ number: NSNumber) -> Bool {
        #if os(Windows)
            // Windows Foundation reports CFBoolean type IDs for small integers
            // 0/1 as well, so the CF check cannot discriminate there; the
            // NSNumber encoding does ("c"/"B" for Bool, integer codes else).
            let objCType = String(cString: number.objCType)
            return objCType == "c" || objCType == "B"
        #else
            #if canImport(CoreFoundation)
                if CFGetTypeID(number) == CFBooleanGetTypeID() {
                    return true
                }
            #endif
            let objCType = String(cString: number.objCType)
            return objCType == "c" || objCType == "B"
        #endif
    }
}

/// Sendable JSON value used by provider DTOs instead of exposing `[String: Any]`.
public enum ClaudeProviderJSONValue: Sendable, Equatable, Codable {
    case null
    case bool(Bool)
    case integer(Int)
    case double(Double)
    case string(String)
    case array([ClaudeProviderJSONValue])
    case object([String: ClaudeProviderJSONValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        #if os(Windows)
            // Windows Foundation JSONDecoder leniently decodes Bool from
            // numeric 0/1, so numbers must be attempted before Bool there.
            if container.decodeNil() {
                self = .null
            } else if let value = try? container.decode(Int.self) {
                self = .integer(value)
            } else if let value = try? container.decode(Double.self) {
                self = .double(value)
            } else if let value = try? container.decode(Bool.self) {
                self = .bool(value)
            } else if let value = try? container.decode(String.self) {
                self = .string(value)
            } else if let value = try? container.decode([ClaudeProviderJSONValue].self) {
                self = .array(value)
            } else if let value = try? container.decode([String: ClaudeProviderJSONValue].self) {
                self = .object(value)
            } else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
            }
        #else
            if container.decodeNil() {
                self = .null
            } else if let value = try? container.decode(Bool.self) {
                self = .bool(value)
            } else if let value = try? container.decode(Int.self) {
                self = .integer(value)
            } else if let value = try? container.decode(Double.self) {
                self = .double(value)
            } else if let value = try? container.decode(String.self) {
                self = .string(value)
            } else if let value = try? container.decode([ClaudeProviderJSONValue].self) {
                self = .array(value)
            } else if let value = try? container.decode([String: ClaudeProviderJSONValue].self) {
                self = .object(value)
            } else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
            }
        #endif
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case let .bool(value):
            try container.encode(value)
        case let .integer(value):
            try container.encode(value)
        case let .double(value):
            try container.encode(value)
        case let .string(value):
            try container.encode(value)
        case let .array(value):
            try container.encode(value)
        case let .object(value):
            try container.encode(value)
        }
    }

    public init(any value: Any) throws {
        switch value {
        case _ as NSNull:
            self = .null
        // JSONSerialization boxes both booleans and numbers as NSNumber. Swift's Bool
        // bridge accepts numeric 0/1 too, so distinguish CFBoolean before any scalar cast.
        case let value as NSNumber:
            if ClaudeProviderJSONBool.isBoolean(value) {
                self = .bool(value.boolValue)
            } else if let exactInteger = Int(value.stringValue) {
                // Preserve large integral values before converting through Double.
                self = .integer(exactInteger)
            } else {
                let double = value.doubleValue
                guard double.isFinite else {
                    throw JSONValueError.unsupportedValue(value.stringValue)
                }
                if let exactInteger = Int(exactly: double) {
                    self = .integer(exactInteger)
                } else {
                    self = .double(double)
                }
            }
        case let value as Bool:
            self = .bool(value)
        case let value as Int:
            self = .integer(value)
        case let value as Double:
            guard value.isFinite else {
                throw JSONValueError.unsupportedValue(String(describing: value))
            }
            if let exactInteger = Int(exactly: value) {
                self = .integer(exactInteger)
            } else {
                self = .double(value)
            }
        case let value as String:
            self = .string(value)
        case let value as [Any]:
            self = try .array(value.map { try ClaudeProviderJSONValue(any: $0) })
        case let value as [String: Any]:
            self = try .object(value.mapValues { try ClaudeProviderJSONValue(any: $0) })
        default:
            throw JSONValueError.unsupportedValue(String(describing: Swift.type(of: value)))
        }
    }

    public var stringValue: String? {
        if case let .string(value) = self { return value }
        return nil
    }

    public var objectValue: [String: ClaudeProviderJSONValue]? {
        if case let .object(value) = self { return value }
        return nil
    }

    public var arrayValue: [ClaudeProviderJSONValue]? {
        if case let .array(value) = self { return value }
        return nil
    }

    public func foundationObject() -> Any {
        switch self {
        case .null:
            NSNull()
        case let .bool(value):
            value
        case let .integer(value):
            value
        case let .double(value):
            value
        case let .string(value):
            value
        case let .array(value):
            value.map { $0.foundationObject() }
        case let .object(value):
            value.mapValues { $0.foundationObject() }
        }
    }

    public enum JSONValueError: Error, Equatable {
        case unsupportedValue(String)
    }
}
