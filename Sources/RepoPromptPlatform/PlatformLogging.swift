import Foundation
#if canImport(OSLog)
    import OSLog
#endif

/// Cross-platform structured logger. Uses `OSLog.Logger` on Apple platforms and
/// stderr formatting on Linux/Windows.
public struct PlatformLogger: Sendable {
    #if canImport(OSLog)
        private let logger: Logger
    #else
        private let subsystem: String
        private let category: String
    #endif

    public init(subsystem: String, category: String) {
        #if canImport(OSLog)
            logger = Logger(subsystem: subsystem, category: category)
        #else
            self.subsystem = subsystem
            self.category = category
        #endif
    }

    public func debug(_ message: String) {
        #if canImport(OSLog)
            logger.debug("\(message, privacy: .public)")
        #else
            #if DEBUG
                emit(level: "DEBUG", message: message)
            #endif
        #endif
    }

    public func info(_ message: String) {
        #if canImport(OSLog)
            logger.info("\(message, privacy: .public)")
        #else
            emit(level: "INFO", message: message)
        #endif
    }

    public func notice(_ message: String) {
        #if canImport(OSLog)
            logger.notice("\(message, privacy: .public)")
        #else
            emit(level: "NOTICE", message: message)
        #endif
    }

    public func warning(_ message: String) {
        #if canImport(OSLog)
            logger.warning("\(message, privacy: .public)")
        #else
            emit(level: "WARNING", message: message)
        #endif
    }

    public func error(_ message: String) {
        #if canImport(OSLog)
            logger.error("\(message, privacy: .public)")
        #else
            emit(level: "ERROR", message: message)
        #endif
    }

    public func fault(_ message: String) {
        #if canImport(OSLog)
            logger.fault("\(message, privacy: .public)")
        #else
            emit(level: "FAULT", message: message)
        #endif
    }

    #if !canImport(OSLog)
        private func emit(level: String, message: String) {
            let line = "[\(level)] [\(subsystem):\(category)] \(message)\n"
            FileHandle.standardError.write(Data(line.utf8))
        }
    #endif
}
