#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif
import Foundation
import RepoPromptC
import RepoPromptPlatform

/// Bounded physical reads for standalone hosts. Permits stay owned by the worker until it
/// settles; cancellation never frees capacity while a filesystem call is still running.
package enum MCPDomainHeadlessFileReader {
    package static let maximumBytes = 10_000_000
    private static let workers = MCPDomainToolResourceAdmissionController(
        limit: MCPDomainToolAdmissionLimits.fileReadPerWindow
    )

    package enum ReadError: Error, Equatable, CustomStringConvertible {
        case tooLarge
        case notRegularFile
        case invalidText
        case changedDuringRead
        case unsafeAdmissionDirectory
        case admissionTimedOut

        package var description: String {
            switch self {
            case .tooLarge: "File exceeds the headless read_file limit of 10,000,000 bytes"
            case .notRegularFile: "read_file requires a regular file"
            case .invalidText: "File is not valid UTF-8 text"
            case .changedDuringRead: "File changed during read; retry against the current file"
            case .unsafeAdmissionDirectory: "Unable to safely acquire shared headless file-read admission"
            case .admissionTimedOut: "Headless file-read admission timed out; retry when active reads have settled"
            }
        }
    }

    package static func read(
        at url: URL,
        startLine: Int?,
        limit: Int?,
        chunkSize: Int = 65536,
        slotDirectory: URL? = nil,
        slotCount: Int = MCPDomainToolAdmissionLimits.fileReadPerWindow,
        didReadChunk: @escaping @Sendable (Int) -> Void = { _ in },
        didWaitForSlot: @escaping @Sendable () -> Void = {},
        admissionDeadline: MCPDomainAdmissionDeadline? = nil,
        onAdmissionWarning: (@Sendable (Int32) -> Void)? = nil
    ) async throws -> String {
        try Task.checkCancellation()
        let path = try physicalPath(url)
        Self.debugMark("physicalPath ok")
        let deadline = admissionDeadline ?? MCPDomainHeadlessReadSlots.deadline()
        do {
            let lease = try await workers.acquire(.appWide, admissionDeadline: deadline)
            Self.debugMark("workers acquire ok")
            defer { lease.release() }
            let hostLease = try await HostResourceBudget.shared.acquire(.io, deadline: deadline)
            Self.debugMark("budget acquire ok")
            defer { hostLease.release() }
            let cancellation = Cancellation()
            return try await withTaskCancellationHandler {
                let result: String = try await withCheckedThrowingContinuation { continuation in
                    DispatchQueue.global(qos: .userInitiated).async {
                        continuation.resume(with: Result {
                            try cancellation.check()
                            let slot = try MCPDomainHeadlessReadSlots.acquire(
                                directory: slotDirectory, count: slotCount, deadline: deadline,
                                checkCancellation: cancellation.check, didWait: didWaitForSlot,
                                warning: onAdmissionWarning
                            )
                            Self.debugMark("slots acquire ok")
                            defer { if let slot { _ = rpce_close_fd(slot) } }
                            for attempt in 0 ... 1 {
                                do {
                                    return try readBlocking(
                                        path: path, startLine: startLine, limit: limit, chunkSize: chunkSize,
                                        cancellation: cancellation, didReadChunk: didReadChunk
                                    )
                                } catch ReadError.changedDuringRead where attempt == 0 {
                                    try cancellation.check()
                                }
                            }
                            throw ReadError.changedDuringRead
                        })
                    }
                }
                try Task.checkCancellation()
                return result
            } onCancel: {
                cancellation.cancel()
            }
        } catch is MCPDomainAdmissionDeadline.Expired {
            throw ReadError.admissionTimedOut
        }
    }

    // Temporary Windows stage marks for the bundle-crash investigation
    // (run 51594677186): the test bundle dies silently inside this read
    // path on Windows; marks show the last completed stage in CI logs.
    private static func debugMark(_ stage: String) {
        #if os(Windows)
            FileHandle.standardError.write(Data("[headless-read] \(stage)\n".utf8))
        #endif
    }

    private final class Cancellation: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false

        func cancel() {
            lock.withLock { cancelled = true }
        }

        func check() throws {
            if lock.withLock({ cancelled }) { throw CancellationError() }
        }
    }

    private static func readBlocking(
        path: String, startLine: Int?, limit: Int?, chunkSize: Int,
        cancellation: Cancellation, didReadChunk: @Sendable (Int) -> Void
    ) throws -> String {
        precondition(chunkSize > 0)
        let fd = try openWithoutSymlinks(path)
        Self.debugMark("openWithoutSymlinks ok")
        defer { _ = rpce_close_fd(fd) }
        var before = rpce_stat_t()
        guard rpce_fstat_fd(fd, &before) == 0 else { throw ReadError.changedDuringRead }
        guard before.st_mode & UInt32(S_IFMT) == UInt32(S_IFREG) else { throw ReadError.notRegularFile }
        guard before.st_size <= Int64(maximumBytes) else { throw ReadError.tooLarge }
        Self.debugMark("fstat ok")
        var selection = Lines(startLine: startLine, limit: limit)
        var line = Data()
        var bytesRead = 0
        let validationOnly = selection.isComplete
        var finished = false
        while !finished {
            try cancellation.check()
            // Read via the fd shim instead of FileHandle: on Windows the
            // traversal leaf fd carries FILE_FLAG_OPEN_REPARSE_POINT
            // (O_NOFOLLOW) and corelibs FileHandle.read kills the bundle
            // on it, while rpce_pread_fd (used by slot admission) works.
            let want = min(chunkSize, maximumBytes - bytesRead + 1)
            var buffer = [UInt8](repeating: 0, count: want)
            let readCount = buffer.withUnsafeMutableBufferPointer {
                rpce_pread_fd(fd, $0.baseAddress, want, Int64(bytesRead))
            }
            guard readCount >= 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO, userInfo: [NSFilePathErrorKey: path])
            }
            Self.debugMark("pread ok")
            let chunk = Data(buffer.prefix(Int(readCount)))
            bytesRead += chunk.count
            guard bytesRead <= maximumBytes else { throw ReadError.tooLarge }
            didReadChunk(bytesRead)
            try cancellation.check()
            if chunk.isEmpty {
                try selection.append(line, hasDelimiter: false)
                break
            }
            for byte in chunk {
                line.append(byte)
                let delimiterBytes: Int
                if byte == 10 || byte == 11 || byte == 12 || byte == 13 {
                    delimiterBytes = 1
                } else if byte == 0x85, line.suffix(2).elementsEqual([0xC2, 0x85]) {
                    delimiterBytes = 2
                } else if byte == 0xA8 || byte == 0xA9,
                          line.suffix(3).elementsEqual([0xE2, 0x80, 0xA8])
                          || line.suffix(3).elementsEqual([0xE2, 0x80, 0xA9])
                {
                    delimiterBytes = 3
                } else {
                    continue
                }
                line.removeLast(delimiterBytes)
                try selection.append(line, hasDelimiter: true)
                line.removeAll(keepingCapacity: true)
                if selection.isComplete, !validationOnly { finished = true
                    break
                }
            }
        }
        try cancellation.check()
        var after = rpce_stat_t()
        var pathMetadata = rpce_stat_t()
        guard rpce_fstat_fd(fd, &after) == 0, rpce_stat_path(path, &pathMetadata) == 0,
              before.st_size == after.st_size,
              before.st_ino == pathMetadata.st_ino, before.st_dev == pathMetadata.st_dev
        else { throw ReadError.changedDuringRead }
        guard before.st_mtim.tv_sec == after.st_mtim.tv_sec,
              before.st_mtim.tv_nsec == after.st_mtim.tv_nsec,
              before.st_ctim.tv_sec == after.st_ctim.tv_sec,
              before.st_ctim.tv_nsec == after.st_ctim.tv_nsec
        else { throw ReadError.changedDuringRead }
        return selection.result
    }

    /// Foundation can spell canonical /private/var and /private/tmp URLs using their
    /// root-owned aliases. Resolve only that trusted top-level alias before admission;
    /// never resolve user-controlled parent components after the authorization boundary.
    private static func physicalPath(_ url: URL) throws -> String {
        #if os(Windows)
            // The trusted-alias canonicalization below is macOS-specific
            // (/private/var). Windows paths are drive-qualified already;
            // treating the drive component as a POSIX anchor made the
            // anchor lstat fail with ENOENT for every fixture path.
            return url.path
        #else
            let path = url.path
            guard let first = path.split(separator: "/").first else { return path }
            let anchor = "/" + first
            var metadata = rpce_stat_t()
            guard rpce_lstat_path(anchor, &metadata) == 0 else { throw POSIXError(.ENOENT) }
            guard metadata.st_mode & UInt32(S_IFMT) == UInt32(S_IFLNK), metadata.st_uid == 0 else { return path }
            guard let resolved = realpath(anchor, nil) else { throw POSIXError(.EIO) }
            defer { free(resolved) }
            return String(cString: resolved) + path.dropFirst(anchor.count)
        #endif
    }

    /// The resolver returns a canonical authorized path. Walk it from a trusted descriptor
    /// without following any new symlink, including parent components replaced during admission.
    private static func openWithoutSymlinks(_ path: String) throws -> Int32 {
        let parts: [String]
        let anchor: String
        #if os(Windows)
            // Split on both separators and anchor at the drive/UNC root
            // explicitly; a drive component resolved through the process
            // current directory is not stable.
            let splitParts = path.split { $0 == "/" || $0 == "\\" }.map(String.init)
            if let first = splitParts.first, first.count == 2, first.hasSuffix(":") {
                anchor = first + "\\"
                parts = Array(splitParts.dropFirst())
            } else if path.hasPrefix("\\\\"), splitParts.count >= 2 {
                anchor = "\\\\\(splitParts[0])\\\(splitParts[1])\\"
                parts = Array(splitParts.dropFirst(2))
            } else {
                anchor = "/"
                parts = splitParts
            }
        #else
            anchor = "/"
            parts = path.split(separator: "/").map(String.init)
        #endif
        var directory = rpce_open_at(AT_FDCWD, anchor, PlatformFileIO.directorySearchOpenFlags | O_NOFOLLOW | O_CLOEXEC, 0)
        guard directory >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO, userInfo: [NSFilePathErrorKey: path, "component": anchor])
        }
        defer { _ = rpce_close_fd(directory) }
        for (index, part) in parts.enumerated() {
            let isLeaf = index == parts.count - 1
            let flags = O_NOFOLLOW | O_CLOEXEC | (isLeaf ? O_RDONLY | O_NONBLOCK : PlatformFileIO.directorySearchOpenFlags)
            let next = rpce_open_at(directory, part, flags, 0)
            guard next >= 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO, userInfo: [NSFilePathErrorKey: path, "component": part])
            }
            if isLeaf { return next }
            _ = rpce_close_fd(directory)
            directory = next
        }
        throw ReadError.notRegularFile
    }

    /// Normalize into bytes, not one String per line (newline-heavy inputs would amplify
    /// memory). Tails scan the bounded normalized buffer backward with constant extra storage.
    private struct Lines {
        let firstIndex: Int
        let count: Int?
        let tailCount: Int?
        var index = 0
        var retained = Data()
        var selectedLineCount = 0

        init(startLine: Int?, limit: Int?) {
            if let startLine, startLine < 0 {
                firstIndex = 0
                count = nil
                tailCount = Int(min(startLine.magnitude, UInt(maximumBytes + 1)))
            } else {
                firstIndex = startLine.map { max(0, $0 - 1) } ?? 0
                count = startLine == nil ? nil : limit.map { max(0, $0) }
                tailCount = nil
            }
        }

        var isComplete: Bool {
            count.map { selectedLineCount >= $0 } ?? false
        }

        mutating func append(_ data: Data, hasDelimiter: Bool) throws {
            guard String(data: data, encoding: .utf8) != nil else { throw ReadError.invalidText }
            defer { index += 1 }
            guard !isComplete, index >= firstIndex else { return }
            // Foundation's whole-file UTF-8 decoder consumes a BOM only at file offset zero.
            // Keep interior U+FEFF even when line slicing makes it the first output scalar.
            if index == 0, data.starts(with: [0xEF, 0xBB, 0xBF]) {
                retained.append(contentsOf: data.dropFirst(3))
            } else {
                retained.append(data)
            }
            selectedLineCount += 1
            if hasDelimiter, !isComplete { retained.append(10) }
        }

        var result: String {
            var start = retained.startIndex
            if let tailCount {
                var remaining = tailCount
                for index in retained.indices.reversed() where retained[index] == 10 {
                    remaining -= 1
                    if remaining == 0 {
                        start = retained.index(after: index)
                        break
                    }
                }
            }
            return String(decoding: retained[start...], as: UTF8.self)
        }
    }
}
