#ifndef REPOPROMPT_PLATFORM_CRYPTO_H
#define REPOPROMPT_PLATFORM_CRYPTO_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Fill `count` cryptographically secure random bytes.
// Returns 0 on success, or an OS/POSIX error code on failure.
int rpce_random_bytes(void *buffer, size_t count);

#ifdef __cplusplus
}
#endif

#endif /* REPOPROMPT_PLATFORM_CRYPTO_H */
