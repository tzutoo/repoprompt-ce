import Foundation

#if os(Windows)
    // The ucrt overlay lacks these POSIX names. Values for the O_* bits are
    // private to this layer: the C shim in RepoPromptC translates exactly
    // these RPCE_O_* bits, while standard access/create bits come from the
    // overlay's <fcntl.h> constants. S_IFMT/S_IFREG/S_IFDIR are provided by
    // the overlay and deliberately not redeclared here.
    typealias mode_t = UInt32
    typealias uid_t = UInt32

    let S_IFLNK: mode_t = 0o120000
    let S_IRUSR: mode_t = 0o0400
    let S_IWUSR: mode_t = 0o0200

    let O_NOFOLLOW: Int32 = 0x0010_0000
    let O_DIRECTORY: Int32 = 0x0020_0000
    let O_CLOEXEC: Int32 = 0x0040_0000
    let O_NONBLOCK: Int32 = 0x0080_0000

    let LOCK_SH: Int32 = 1
    let LOCK_EX: Int32 = 2
    let LOCK_NB: Int32 = 4
    let LOCK_UN: Int32 = 8

    let AT_FDCWD: Int32 = -100
    let AT_SYMLINK_NOFOLLOW: Int32 = 0x100
    let AT_REMOVEDIR: Int32 = 0x200

    let R_OK: Int32 = 4
    let W_OK: Int32 = 2
    let X_OK: Int32 = 1

    let ELOOP: Int32 = 114 // toolchain <errno.h> value emitted by the rpce shim
#endif
