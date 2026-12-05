#ifndef REPOPROMPT_PLATFORM_CREDENTIALS_H
#define REPOPROMPT_PLATFORM_CREDENTIALS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Error return codes for Windows Credential Manager shim.
enum {
    RPCE_CRED_OK        = 0,
    RPCE_CRED_NOT_FOUND = 1,
    RPCE_CRED_UNSUP     = 2,
    RPCE_CRED_INVALID   = 3,
    RPCE_CRED_IO_ERROR  = 4
};

// Write UTF-8 secret into OS credential vault (Windows CredWriteW).
int rpce_cred_write(const char *target_name, const char *username, const uint8_t *secret, size_t secret_len);

// Read UTF-8 secret from OS credential vault (Windows CredReadW).
// Caller must release *out_secret with rpce_cred_free_buffer().
int rpce_cred_read(const char *target_name, uint8_t **out_secret, size_t *out_len);

// Delete secret from OS credential vault (Windows CredDeleteW).
int rpce_cred_delete(const char *target_name);

// Securely zero and free a buffer returned by rpce_cred_read.
void rpce_cred_free_buffer(uint8_t *buffer, size_t len);

#ifdef __cplusplus
}
#endif

#endif /* REPOPROMPT_PLATFORM_CREDENTIALS_H */
