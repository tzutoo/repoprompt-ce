import Foundation

#if os(Windows)
    // The ucrt overlay lacks these POSIX names. O_* values match the
    // RPCE_O_* bits the RepoPromptC shim translates. Mirrors the
    // DomainRuntime/FileSystem compat shims.
    package typealias mode_t = UInt32
    package typealias dev_t = UInt64
    package typealias ino_t = UInt64
    package typealias pid_t = Int32

    let S_IFLNK: mode_t = 0o120000
    let S_IRUSR: mode_t = 0o0400
    let S_IWUSR: mode_t = 0o0200
    let S_IRWXU: mode_t = 0o0700

    let SIGTERM: Int32 = 15
    let SIGKILL: Int32 = 9

    let O_NOFOLLOW: Int32 = 0x0010_0000
    let O_DIRECTORY: Int32 = 0x0020_0000
    let O_CLOEXEC: Int32 = 0x0040_0000
    let O_NONBLOCK: Int32 = 0x0080_0000

    let AT_FDCWD: Int32 = -100

    let ELOOP: Int32 = 114 // toolchain <errno.h> value emitted by the rpce shim
    let ESTALE: Int32 = 116 // ENOTSUP intentionally not defined here (overlay value matches shim)

    let LOCK_EX: Int32 = 2
    let LOCK_NB: Int32 = 4
    let LOCK_UN: Int32 = 8
#endif
