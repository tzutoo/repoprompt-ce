import Foundation
import Logging
import MCP
import RepoPromptShared

#if os(Windows)
    /// Windows stub for the bootstrap-socket MCP transport. The real
    /// transport wraps an already-connected UNIX socket fd and drives it
    /// with DispatchSourceRead; no bootstrap socket (and no app host)
    /// exists on Windows in this layer, and headless repoprompt-mcp
    /// speaks stdio. Construction therefore fails closed as
    /// "app not running", matching InteractiveMCPClientSession's gated
    /// handshake. The remaining members exist only to satisfy the
    /// Transport protocol and the session's compile-time references;
    /// they are unreachable because init always throws.
    public actor BootstrapSocketMCPTransport: Transport {
        public nonisolated let logger: Logger

        public init(
            connectedFD: Int32,
            logger: Logger? = nil,
            writeStallTimeout: TimeInterval = MCPTimeoutPolicy.transportWriteStallTimeoutSeconds,
            writePollIntervalMilliseconds: Int32 = 250,
            receiveBufferCapacity: Int = 1024
        ) throws {
            _ = connectedFD
            _ = writeStallTimeout
            _ = writePollIntervalMilliseconds
            _ = receiveBufferCapacity
            self.logger = logger ?? Logger(label: "mcp.transport.socket") { _ in
                SwiftLogNoOpLogHandler()
            }
            throw InteractiveSessionError.appNotRunning
        }

        public func connect() async throws {
            throw InteractiveSessionError.appNotRunning
        }

        public func disconnect() async {}

        public func send(_ message: Data) async throws {
            _ = message
            throw InteractiveSessionError.appNotRunning
        }

        public func receive() -> AsyncThrowingStream<Data, Swift.Error> {
            AsyncThrowingStream { continuation in
                continuation.yield(with: .failure(InteractiveSessionError.appNotRunning))
            }
        }

        func setWriteDeadline(_ deadline: ContinuousClock.Instant?) {
            _ = deadline
        }
    }
#endif
