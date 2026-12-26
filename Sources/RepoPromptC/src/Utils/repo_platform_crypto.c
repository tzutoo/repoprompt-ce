#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE
#endif

#include "repo_platform_crypto.h"

#include <errno.h>

#if defined(__APPLE__)
#include <sys/random.h>
#elif defined(__linux__)
#include <sys/random.h>
#elif defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <bcrypt.h>
#endif

int rpce_random_bytes(void *buffer, size_t count) {
    if (count == 0) return 0;
    if (buffer == NULL) return EINVAL;

    uint8_t *cursor = (uint8_t *)buffer;
    size_t remaining = count;

#if defined(__APPLE__)
    while (remaining > 0) {
        size_t chunk = remaining > 256 ? 256 : remaining;
        if (getentropy(cursor, chunk) != 0) {
            return errno ? errno : EIO;
        }
        cursor += chunk;
        remaining -= chunk;
    }
    return 0;
#elif defined(__linux__)
    while (remaining > 0) {
        ssize_t n = getrandom(cursor, remaining, 0);
        if (n < 0) {
            if (errno == EINTR) continue;
            return errno ? errno : EIO;
        }
        if (n == 0) return EIO;
        cursor += (size_t)n;
        remaining -= (size_t)n;
    }
    return 0;
#elif defined(_WIN32)
    while (remaining > 0) {
        ULONG chunk = remaining > 0x7FFFFFFFu ? 0x7FFFFFFFu : (ULONG)remaining;
        NTSTATUS status = BCryptGenRandom(NULL, cursor, chunk, BCRYPT_USE_SYSTEM_PREFERRED_RNG);
        if (status != 0) {
            return EIO;
        }
        cursor += chunk;
        remaining -= chunk;
    }
    return 0;
#else
    (void)cursor;
    (void)remaining;
    return ENOTSUP;
#endif
}
