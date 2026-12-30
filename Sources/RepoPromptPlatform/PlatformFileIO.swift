#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(ucrt)
    import ucrt
#endif
import Foundation
import RepoPromptC

public enum PlatformFileIOError: Error, Equatable, Sendable {
    case osError(operation: String, code: Int32)
    case lockContended
    case invalidPath(String)
}

public enum PlatformFileIO {
    public static var directorySearchOpenFlags: Int32 {
        rpce_directory_search_flags()
    }

    public static func atomicRename(from sourceURL: URL, to destinationURL: URL) throws {
        let fromPath = PlatformPath.fileSystemPath(from: sourceURL)
        let toPath = PlatformPath.fileSystemPath(from: destinationURL)
        let rc = fromPath.withCString { fromC in
            toPath.withCString { toC in
                rpce_rename_atomic_path(fromC, toC)
            }
        }
        guard rc == 0 else {
            throw PlatformFileIOError.osError(operation: "atomicRename", code: rc)
        }
    }

    public static func availableBytes(at url: URL) throws -> UInt64 {
        let path = PlatformPath.fileSystemPath(from: url)
        var bytes: UInt64 = 0
        let rc = path.withCString { cPath in
            rpce_filesystem_available_bytes(cPath, &bytes)
        }
        guard rc == 0 else {
            throw PlatformFileIOError.osError(operation: "availableBytes", code: rc)
        }
        return bytes
    }

    public static func isReflinkCandidate(at url: URL) -> Bool {
        let path = PlatformPath.fileSystemPath(from: url)
        return path.withCString { cPath in
            rpce_filesystem_reflink_candidate(cPath) == 1
        }
    }

    public static func cloneFile(from sourceURL: URL, to destinationURL: URL) throws {
        let srcPath = PlatformPath.fileSystemPath(from: sourceURL)
        let dstPath = PlatformPath.fileSystemPath(from: destinationURL)
        let rc = srcPath.withCString { srcC in
            dstPath.withCString { dstC in
                rpce_clone_file_path(srcC, dstC)
            }
        }
        guard rc == 0 else {
            throw PlatformFileIOError.osError(operation: "cloneFile", code: rc)
        }
    }

    public static func createPrivateDirectory(at url: URL) throws {
        #if os(Windows)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: nil)
        #else
            try FileManager.default.createDirectory(
                at: url,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        #endif
    }

    /// Detects whether `directoryURL` resides on a case-sensitive volume/directory
    /// without relying on Apple-only `URLResourceValues.volumeSupportsCaseSensitiveNames` on Linux/Windows.
    public static func isCaseSensitiveVolume(at directoryURL: URL) -> Bool {
        #if os(macOS)
            if let values = try? directoryURL.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]),
               let sensitive = values.volumeSupportsCaseSensitiveNames
            {
                return sensitive
            }
        #endif
        let fm = FileManager.default
        let basePath = PlatformPath.fileSystemPath(from: directoryURL)
        // Probe using a case-distinct sibling lookup of an existing entry if possible.
        if let entries = try? fm.contentsOfDirectory(atPath: basePath) {
            for entry in entries {
                let swapped = Self.swapFirstASCIILetterCase(entry)
                if swapped != entry {
                    let candidateURL = directoryURL.appendingPathComponent(swapped)
                    return !fm.fileExists(atPath: PlatformPath.fileSystemPath(from: candidateURL))
                }
            }
        }
        #if os(Linux)
            return true
        #else
            return false
        #endif
    }

    public static func openLockFile(at url: URL) throws -> rpce_file_handle_t {
        let path = PlatformPath.fileSystemPath(from: url)
        var handle = rpce_file_handle_t(raw: -1)
        let rc = path.withCString { cPath in
            rpce_open_lock_file(cPath, &handle)
        }
        guard rc == 0 else {
            throw PlatformFileIOError.osError(operation: "openLockFile", code: rc)
        }
        return handle
    }

    public static func closeHandle(_ handle: rpce_file_handle_t) {
        _ = rpce_close_file_handle(handle)
    }

    public static func withExclusiveLock<T>(
        at lockURL: URL,
        nonBlocking: Bool = true,
        _ operation: () throws -> T
    ) throws -> T {
        let handle = try openLockFile(at: lockURL)
        defer { closeHandle(handle) }
        try lock(handle: handle, exclusive: true, nonBlocking: nonBlocking)
        defer { try? unlock(handle: handle) }
        return try operation()
    }

    public static func lock(handle: rpce_file_handle_t, exclusive: Bool, nonBlocking: Bool) throws {
        let rc = rpce_file_lock(handle, exclusive, nonBlocking)
        if rc == 0 { return }
        if rc == EWOULDBLOCK || rc == EAGAIN {
            throw PlatformFileIOError.lockContended
        }
        throw PlatformFileIOError.osError(operation: "fileLock", code: rc)
    }

    public static func downgradeLockToShared(handle: rpce_file_handle_t, nonBlocking: Bool) throws {
        let rc = rpce_file_lock_downgrade_to_shared(handle, nonBlocking)
        if rc == 0 { return }
        if rc == EWOULDBLOCK || rc == EAGAIN {
            throw PlatformFileIOError.lockContended
        }
        throw PlatformFileIOError.osError(operation: "downgradeLockToShared", code: rc)
    }

    public static func unlock(handle: rpce_file_handle_t) throws {
        let rc = rpce_file_unlock(handle)
        guard rc == 0 else {
            throw PlatformFileIOError.osError(operation: "fileUnlock", code: rc)
        }
    }

    private static func swapFirstASCIILetterCase(_ text: String) -> String {
        var bytes = Array(text.utf8)
        for index in bytes.indices {
            let b = bytes[index]
            if b >= 0x41, b <= 0x5A {
                bytes[index] = b + 32
                return String(decoding: bytes, as: UTF8.self)
            }
            if b >= 0x61, b <= 0x7A {
                bytes[index] = b - 32
                return String(decoding: bytes, as: UTF8.self)
            }
        }
        return text
    }
}

/// Pure-Swift MIME / extension / magic-byte classifier replacing `UniformTypeIdentifiers` on non-Apple OSes.
public enum PlatformUTType: String, Sendable, Equatable {
    case png = "image/png"
    case jpeg = "image/jpeg"
    case gif = "image/gif"
    case webp = "image/webp"
    case heic = "image/heic"
    case avif = "image/avif"
    case tiff = "image/tiff"
    case bmp = "image/bmp"
    case pdf = "application/pdf"
    case json = "application/json"
    case markdown = "text/markdown"
    case plainText = "text/plain"

    public var mimeType: String {
        rawValue
    }

    public var isImage: Bool {
        switch self {
        case .png, .jpeg, .gif, .webp, .heic, .avif, .tiff, .bmp: true
        case .pdf, .json, .markdown, .plainText: false
        }
    }

    public static func fromFileExtension(_ ext: String) -> PlatformUTType? {
        switch ext.lowercased() {
        case "png": .png
        case "jpg", "jpeg": .jpeg
        case "gif": .gif
        case "webp": .webp
        case "heic", "heif": .heic
        case "avif": .avif
        case "tif", "tiff": .tiff
        case "bmp": .bmp
        case "pdf": .pdf
        case "json": .json
        case "md", "markdown": .markdown
        case "txt", "log": .plainText
        default: nil
        }
    }

    public static func fromMagicBytes(_ data: Data) -> PlatformUTType? {
        let bytes = [UInt8](data.prefix(16))
        if bytes.count >= 8, bytes[0 ... 7].elementsEqual([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) {
            return .png
        }
        if bytes.count >= 3, bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF {
            return .jpeg
        }
        if bytes.count >= 6,
           bytes[0 ... 5].elementsEqual([0x47, 0x49, 0x46, 0x38, 0x37, 0x61])
           || bytes[0 ... 5].elementsEqual([0x47, 0x49, 0x46, 0x38, 0x39, 0x61])
        {
            return .gif
        }
        if bytes.count >= 12,
           bytes[0 ... 3].elementsEqual([0x52, 0x49, 0x46, 0x46]),
           bytes[8 ... 11].elementsEqual([0x57, 0x45, 0x42, 0x50])
        {
            return .webp
        }
        if bytes.count >= 5, bytes[0 ... 4].elementsEqual([0x25, 0x50, 0x44, 0x46, 0x2D]) {
            return .pdf
        }
        if bytes.count >= 2, bytes[0] == 0x42, bytes[1] == 0x4D {
            return .bmp
        }
        if bytes.count >= 4,
           bytes[0 ... 3].elementsEqual([0x49, 0x49, 0x2A, 0x00])
           || bytes[0 ... 3].elementsEqual([0x4D, 0x4D, 0x00, 0x2A])
        {
            return .tiff
        }
        if bytes.count >= 12, bytes[4 ... 7].elementsEqual([0x66, 0x74, 0x79, 0x70]) {
            let brand = String(decoding: bytes[8 ... 11], as: UTF8.self)
            if brand == "heic" || brand == "heix" || brand == "mif1" || brand == "msf1" {
                return .heic
            }
            if brand == "avif" || brand == "avis" {
                return .avif
            }
        }
        return nil
    }
}

#if canImport(Darwin) || canImport(Glibc) || os(Windows)
    /// Explicit POSIX syscall namespace avoiding local method name shadowing (`close`/`read`/`write`)
    /// without binding call sites to `Darwin.*`. On Windows the fd-based
    /// members forward to the RepoPromptC rpce_* shim (same signatures,
    /// CRT-fd semantics); the socket members stay POSIX-only because
    /// their signatures reference sockaddr/pollfd types that do not exist
    /// in the ucrt overlay, and no Windows-compiled code calls them.
    public enum PlatformPOSIX {
        #if os(Windows)
            public typealias mode_t = UInt32
            public typealias off_t = Int64
            private static let atFDCWD: Int32 = -100
        #endif

        @discardableResult
        public static func open(_ path: UnsafePointer<CChar>, _ oflag: Int32) -> Int32 {
            #if os(Windows)
                return rpce_open_at(atFDCWD, String(cString: path), oflag, 0)
            #elseif canImport(Darwin)
                return Darwin.open(path, oflag)
            #else
                return Glibc.open(path, oflag)
            #endif
        }

        @discardableResult
        public static func open(_ path: UnsafePointer<CChar>, _ oflag: Int32, _ mode: mode_t) -> Int32 {
            #if os(Windows)
                return rpce_open_at(atFDCWD, String(cString: path), oflag, UInt32(mode))
            #elseif canImport(Darwin)
                return Darwin.open(path, oflag, mode)
            #else
                return Glibc.open(path, oflag, mode)
            #endif
        }

        @discardableResult
        public static func close(_ fd: Int32) -> Int32 {
            #if os(Windows)
                return rpce_close_fd(fd)
            #elseif canImport(Darwin)
                return Darwin.close(fd)
            #else
                return Glibc.close(fd)
            #endif
        }

        #if os(Windows)
            public static let lockExclusive: Int32 = 2
            public static let lockNonBlocking: Int32 = 4
            public static let lockUnlock: Int32 = 8
        #else
            public static var lockExclusive: Int32 {
                LOCK_EX
            }

            public static var lockNonBlocking: Int32 {
                LOCK_NB
            }

            public static var lockUnlock: Int32 {
                LOCK_UN
            }
        #endif

        @discardableResult
        public static func chmod(_ path: String, _ mode: mode_t) -> Int32 {
            #if os(Windows)
                // Windows has no mode bits; rpce_fchmod_fd accepts and ignores
                // them. Open first so a missing path still fails like POSIX chmod.
                let fd = rpce_open_at(atFDCWD, path, 0, 0)
                guard fd >= 0 else { return -1 }
                defer { _ = rpce_close_fd(fd) }
                return rpce_fchmod_fd(fd, UInt32(mode))
            #elseif canImport(Darwin)
                return Darwin.chmod(path, mode)
            #else
                return Glibc.chmod(path, mode)
            #endif
        }

        @discardableResult
        public static func flock(_ fd: Int32, _ operation: Int32) -> Int32 {
            rpce_flock_fd(fd, operation)
        }

        public static func read(_ fd: Int32, _ buf: UnsafeMutableRawPointer?, _ count: Int) -> Int {
            #if os(Windows)
                guard let buf else {
                    errno = 14 // EFAULT
                    return -1
                }
                return Int(rpce_read_fd(fd, buf, count))
            #elseif canImport(Darwin)
                return Darwin.read(fd, buf, count)
            #else
                return Glibc.read(fd, buf, count)
            #endif
        }

        public static func write(_ fd: Int32, _ buf: UnsafeRawPointer?, _ count: Int) -> Int {
            #if os(Windows)
                guard let buf else {
                    errno = 14 // EFAULT
                    return -1
                }
                return Int(rpce_write_fd(fd, buf, count))
            #elseif canImport(Darwin)
                return Darwin.write(fd, buf, count)
            #else
                return Glibc.write(fd, buf, count)
            #endif
        }

        public static func pread(_ fd: Int32, _ buf: UnsafeMutableRawPointer?, _ count: Int, _ offset: off_t) -> Int {
            #if os(Windows)
                guard let buf else {
                    errno = 14 // EFAULT
                    return -1
                }
                return Int(rpce_pread_fd(fd, buf, count, Int64(offset)))
            #elseif canImport(Darwin)
                return Darwin.pread(fd, buf, count, offset)
            #else
                return Glibc.pread(fd, buf, count, offset)
            #endif
        }

        public static func readNonBlocking(_ fd: Int32, _ buf: UnsafeMutableRawPointer?, _ count: Int) -> Int {
            #if os(Windows)
                guard let buf else {
                    errno = 14 // EFAULT
                    return -1
                }
                return Int(rpce_read_fd_nb(fd, buf, count))
            #elseif canImport(Darwin)
                return Darwin.read(fd, buf, count)
            #else
                return Glibc.read(fd, buf, count)
            #endif
        }

        @discardableResult
        public static func setNonBlocking(_ fd: Int32, _ enabled: Bool) -> Int32 {
            rpce_fd_set_nonblocking(fd, enabled ? 1 : 0)
        }

        public static func access(_ path: UnsafePointer<CChar>, _ mode: Int32) -> Int32 {
            #if os(Windows)
                return rpce_access_path(String(cString: path), mode)
            #elseif canImport(Darwin)
                return Darwin.access(path, mode)
            #else
                return Glibc.access(path, mode)
            #endif
        }

        #if !os(Windows)
            public static var sockStream: Int32 {
                #if canImport(Darwin)
                    return SOCK_STREAM
                #else
                    return Int32(SOCK_STREAM.rawValue)
                #endif
            }

            public static func socket(_ domain: Int32, _ type: Int32, _ proto: Int32) -> Int32 {
                #if canImport(Darwin)
                    return Darwin.socket(domain, type, proto)
                #else
                    return Glibc.socket(domain, type, proto)
                #endif
            }

            public static func connect(_ fd: Int32, _ addr: UnsafePointer<sockaddr>, _ len: socklen_t) -> Int32 {
                #if canImport(Darwin)
                    return Darwin.connect(fd, addr, len)
                #else
                    return Glibc.connect(fd, addr, len)
                #endif
            }

            public static func bind(_ fd: Int32, _ addr: UnsafePointer<sockaddr>, _ len: socklen_t) -> Int32 {
                #if canImport(Darwin)
                    return Darwin.bind(fd, addr, len)
                #else
                    return Glibc.bind(fd, addr, len)
                #endif
            }

            public static func listen(_ fd: Int32, _ backlog: Int32) -> Int32 {
                #if canImport(Darwin)
                    return Darwin.listen(fd, backlog)
                #else
                    return Glibc.listen(fd, backlog)
                #endif
            }

            public static func accept(_ fd: Int32, _ addr: UnsafeMutablePointer<sockaddr>?, _ len: UnsafeMutablePointer<socklen_t>?) -> Int32 {
                #if canImport(Darwin)
                    return Darwin.accept(fd, addr, len)
                #else
                    return Glibc.accept(fd, addr, len)
                #endif
            }

            @discardableResult
            public static func shutdown(_ fd: Int32, _ how: Int32) -> Int32 {
                #if canImport(Darwin)
                    return Darwin.shutdown(fd, how)
                #else
                    return Glibc.shutdown(fd, how)
                #endif
            }

            public static func poll(_ fds: UnsafeMutablePointer<pollfd>, _ nfds: nfds_t, _ timeout: Int32) -> Int32 {
                #if canImport(Darwin)
                    return Darwin.poll(fds, nfds, timeout)
                #else
                    return Glibc.poll(fds, nfds, timeout)
                #endif
            }

            public static func recv(_ fd: Int32, _ buf: UnsafeMutableRawPointer?, _ len: Int, _ flags: Int32) -> Int {
                #if canImport(Darwin)
                    return Darwin.recv(fd, buf, len, flags)
                #else
                    return Glibc.recv(fd, buf, len, flags)
                #endif
            }
        #endif

        public static func socketpair(_ domain: Int32, _ type: Int32, _ proto: Int32, _ fds: UnsafeMutablePointer<Int32>) -> Int32 {
            #if os(Windows)
                return rpce_socketpair(domain, type, proto, fds)
            #elseif canImport(Darwin)
                return Darwin.socketpair(domain, type, proto, fds)
            #else
                return Glibc.socketpair(domain, type, proto, fds)
            #endif
        }

        public static func lseek(_ fd: Int32, _ offset: Int64, _ whence: Int32) -> Int64 {
            #if os(Windows)
                return rpce_lseek_fd(fd, offset, whence)
            #elseif canImport(Darwin)
                return Int64(Darwin.lseek(fd, off_t(offset), whence))
            #else
                return Int64(Glibc.lseek(fd, off_t(offset), whence))
            #endif
        }

        @discardableResult
        public static func disableSigPipe(_ fd: Int32) -> Int32 {
            #if canImport(Darwin)
                var noSigPipe: Int32 = 1
                return setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
            #else
                return 0
            #endif
        }

        public static func copyCString(_ string: String, into destination: UnsafeMutablePointer<CChar>, maxBytes: Int) {
            guard maxBytes > 0 else { return }
            let utf8 = Array(string.utf8.prefix(maxBytes - 1))
            for (index, byte) in utf8.enumerated() {
                destination[index] = CChar(bitPattern: byte)
            }
            destination[utf8.count] = 0
        }
    }
#endif
