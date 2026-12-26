#if canImport(Darwin)
    import Darwin
    import Darwin.POSIX.fcntl
#elseif canImport(Glibc)
    import Glibc
#endif
import RepoPromptPlatform

public enum POSIXDescriptorConfigurationError: Error, Equatable, Sendable {
    case invalidFileDescriptor(fd: Int32)
    case getDescriptorFlagsFailed(fd: Int32, errno: Int32)
    case setDescriptorFlagsFailed(fd: Int32, errno: Int32)

    public var errnoValue: Int32 {
        switch self {
        case .invalidFileDescriptor:
            #if canImport(Darwin) || canImport(Glibc)
                EBADF
            #else
                9
            #endif
        case let .getDescriptorFlagsFailed(_, errno), let .setDescriptorFlagsFailed(_, errno):
            errno
        }
    }
}

public enum POSIXDescriptorSupport {
    public static func setCloseOnExec(_ fd: Int32) throws {
        guard fd >= 0 else {
            throw POSIXDescriptorConfigurationError.invalidFileDescriptor(fd: fd)
        }

        #if canImport(Darwin) || canImport(Glibc)
            let flags = fcntl(fd, F_GETFD)
            guard flags != -1 else {
                throw POSIXDescriptorConfigurationError.getDescriptorFlagsFailed(fd: fd, errno: errno)
            }

            guard fcntl(fd, F_SETFD, Int32(flags) | Int32(FD_CLOEXEC)) != -1 else {
                throw POSIXDescriptorConfigurationError.setDescriptorFlagsFailed(fd: fd, errno: errno)
            }
        #endif
    }

    public static func shutdownSocketReadWrite(_ fd: Int32) {
        guard fd >= 0 else { return }
        #if canImport(Darwin) || canImport(Glibc)
            _ = PlatformPOSIX.shutdown(fd, Int32(SHUT_RDWR))
        #endif
    }
}
