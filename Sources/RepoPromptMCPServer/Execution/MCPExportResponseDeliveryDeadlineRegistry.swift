import Foundation
import MCP
import RepoPromptShared

package final class MCPExportResponseDeliveryDeadlineRegistry: @unchecked Sendable {
    package struct Token: Hashable {
        fileprivate let connectionID: String
        fileprivate let connectionGeneration: UInt64
        fileprivate let requestID: JSONRPCBridgeID
    }

    package struct DispatchIdentity: Equatable {
        package let connectionID: String
        package let connectionGeneration: UInt64
        package let requestID: JSONRPCBridgeID
    }

    package struct Deadline: @unchecked Sendable {
        package let instant: Duration
        package let now: @Sendable () -> Duration

        package var hasExpired: Bool {
            now() >= instant
        }

        package var remainingSeconds: TimeInterval {
            let remaining = instant - now()
            guard remaining > .zero else { return 0 }
            let components = remaining.components
            return TimeInterval(components.seconds)
                + TimeInterval(components.attoseconds) / 1_000_000_000_000_000_000
        }
    }

    package static let shared = MCPExportResponseDeliveryDeadlineRegistry()

    package static let requestIdentityArgumentKey = "_repoprompt_transport_request_identity"

    private let lock = NSLock()
    private var pendingRequests: Set<Token> = []
    private var deadlines: [Token: Deadline] = [:]

    private init() {}

    /// Carries the transport-observed JSON-RPC identity through SDK dispatch without
    /// relying on handler admission order, which may differ from socket frame order.
    @discardableResult
    package func recordAcceptedClientFrame(
        _ frame: Data,
        connectionID: String,
        connectionGeneration: UInt64
    ) -> Data {
        let hadNewline = frame.last == UInt8(ascii: "\n")
        guard let json = try? JSONSerialization.jsonObject(with: frame) else { return frame }
        var recordedTokens: [Token] = []

        func annotate(_ value: Any) -> Any {
            if var object = value as? [String: Any] {
                guard object["method"] as? String == "tools/call",
                      let requestID = JSONRPCBridgeID.parseJSONValue(object["id"]),
                      requestID != .null,
                      var params = object["params"] as? [String: Any],
                      let requestedToolName = params["name"] as? String
                else { return object }
                let canonicalToolName = MCPToolNameCanonicalizer.canonicalToolName(for: requestedToolName)
                guard canonicalToolName == "prompt" || canonicalToolName == "workspace_context" else {
                    return object
                }
                var arguments: [String: Any] = [:]
                if let presentArguments = params["arguments"] {
                    // Only absent arguments may be synthesized. Substituting an empty object for a
                    // present-but-malformed value would hand the SDK a well-formed call and silently
                    // run the default read, so leave such a request untouched for validation to reject.
                    guard let objectArguments = presentArguments as? [String: Any] else { return object }
                    arguments = objectArguments
                }
                arguments[Self.requestIdentityArgumentKey] = [
                    "connection_id": connectionID,
                    "connection_generation": String(connectionGeneration),
                    "request_id": requestID.description
                ]
                params["arguments"] = arguments
                object["params"] = params
                recordedTokens.append(Token(
                    connectionID: connectionID,
                    connectionGeneration: connectionGeneration,
                    requestID: requestID
                ))
                return object
            }
            if let batch = value as? [Any] {
                return batch.map(annotate)
            }
            return value
        }

        let annotated = annotate(json)
        guard !recordedTokens.isEmpty,
              var encoded = try? JSONSerialization.data(withJSONObject: annotated, options: [.sortedKeys])
        else { return frame }
        if hadNewline { encoded.append(UInt8(ascii: "\n")) }
        lock.withLock { pendingRequests.formUnion(recordedTokens) }
        return encoded
    }

    package static func dispatchIdentity(from value: Value?) -> DispatchIdentity? {
        guard let object = value?.objectValue,
              let connectionID = object["connection_id"]?.stringValue,
              let generationString = object["connection_generation"]?.stringValue,
              let connectionGeneration = UInt64(generationString),
              let requestIDString = object["request_id"]?.stringValue,
              let requestID = JSONRPCBridgeID.parseFaultSelector(requestIDString),
              requestID != .null
        else { return nil }
        return DispatchIdentity(
            connectionID: connectionID,
            connectionGeneration: connectionGeneration,
            requestID: requestID
        )
    }

    package func claimToolRequest(
        connectionID: String,
        connectionGeneration: UInt64,
        requestID: JSONRPCBridgeID
    ) -> Token? {
        let token = Token(
            connectionID: connectionID,
            connectionGeneration: connectionGeneration,
            requestID: requestID
        )
        return lock.withLock {
            guard pendingRequests.remove(token) != nil else { return nil }
            return token
        }
    }

    #if DEBUG
        func deadlineForTesting(
            connectionID: String,
            connectionGeneration: UInt64,
            requestID: JSONRPCBridgeID
        ) -> Deadline? {
            lock.withLock {
                deadlines[Token(
                    connectionID: connectionID,
                    connectionGeneration: connectionGeneration,
                    requestID: requestID
                )]
            }
        }
    #endif

    package func install(_ deadline: Deadline, for token: Token) {
        lock.withLock { deadlines[token] = deadline }
    }

    package func deadline(
        forServerFrame frame: Data,
        connectionID: String,
        connectionGeneration: UInt64
    ) -> Deadline? {
        let responseIDs = JSONRPCBridgeFrameInspector.inspectPermissively(
            frame,
            direction: .serverToClient
        ).compactMap(\.id)
        return lock.withLock {
            responseIDs.compactMap { requestID in
                deadlines[Token(
                    connectionID: connectionID,
                    connectionGeneration: connectionGeneration,
                    requestID: requestID
                )]
            }.min { $0.instant < $1.instant }
        }
    }

    package func completeServerFrame(
        _ frame: Data,
        connectionID: String,
        connectionGeneration: UInt64
    ) {
        let responseIDs = JSONRPCBridgeFrameInspector.inspectPermissively(
            frame,
            direction: .serverToClient
        ).compactMap(\.id)
        lock.withLock {
            for requestID in responseIDs {
                deadlines.removeValue(forKey: Token(
                    connectionID: connectionID,
                    connectionGeneration: connectionGeneration,
                    requestID: requestID
                ))
            }
        }
    }

    package func removeConnection(connectionID: String, connectionGeneration: UInt64) {
        lock.withLock {
            pendingRequests = pendingRequests.filter {
                $0.connectionID != connectionID
                    || $0.connectionGeneration != connectionGeneration
            }
            deadlines = deadlines.filter {
                $0.key.connectionID != connectionID
                    || $0.key.connectionGeneration != connectionGeneration
            }
        }
    }
}
