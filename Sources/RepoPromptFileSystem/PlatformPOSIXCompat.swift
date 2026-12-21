import Foundation

#if os(Windows)
    // The ucrt overlay lacks these POSIX names. O_* values are private to
    // this layer: the C shim in RepoPromptC translates exactly these
    // RPCE_O_* bits, while standard access/create bits come from the
    // overlay's <fcntl.h> constants. Mirrors DomainRuntimePOSIXShim.
    let O_NOFOLLOW: Int32 = 0x0010_0000
    let O_CLOEXEC: Int32 = 0x0040_0000

    let AT_FDCWD: Int32 = -100

    let ELOOP: Int32 = 40
#endif
