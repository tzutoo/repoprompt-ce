#include "repo_platform_credentials.h"

#include <stdlib.h>
#include <string.h>

#if defined(_WIN32)

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <wincred.h>

static int rpce_cred_utf8_to_wide(const char *src, wchar_t *dst, int cap) {
    if (!src || !dst || cap <= 0) return -1;
    int len = MultiByteToWideChar(CP_UTF8, 0, src, -1, dst, cap);
    return len > 0 ? len : -1;
}

int rpce_cred_write(const char *target_name, const char *username, const uint8_t *secret, size_t secret_len) {
    if (!target_name || (!secret && secret_len > 0) || secret_len > CRED_MAX_CREDENTIAL_BLOB_SIZE) {
        return RPCE_CRED_INVALID;
    }
    wchar_t wtarget[512];
    wchar_t wuser[512];
    if (rpce_cred_utf8_to_wide(target_name, wtarget, 512) <= 0) {
        return RPCE_CRED_INVALID;
    }
    if (username && username[0] != '\0') {
        if (rpce_cred_utf8_to_wide(username, wuser, 512) <= 0) {
            return RPCE_CRED_INVALID;
        }
    } else {
        wuser[0] = L'\0';
    }

    CREDENTIALW cred;
    memset(&cred, 0, sizeof(cred));
    cred.Type = CRED_TYPE_GENERIC;
    cred.TargetName = wtarget;
    cred.CredentialBlobSize = (DWORD)secret_len;
    cred.CredentialBlob = (LPBYTE)secret;
    cred.Persist = CRED_PERSIST_LOCAL_MACHINE;
    cred.UserName = wuser[0] != L'\0' ? wuser : wtarget;

    return CredWriteW(&cred, 0) ? RPCE_CRED_OK : RPCE_CRED_IO_ERROR;
}

int rpce_cred_read(const char *target_name, uint8_t **out_secret, size_t *out_len) {
    if (!target_name || !out_secret || !out_len) return RPCE_CRED_INVALID;
    *out_secret = NULL;
    *out_len = 0;

    wchar_t wtarget[512];
    if (rpce_cred_utf8_to_wide(target_name, wtarget, 512) <= 0) {
        return RPCE_CRED_INVALID;
    }

    PCREDENTIALW cred = NULL;
    if (!CredReadW(wtarget, CRED_TYPE_GENERIC, 0, &cred)) {
        DWORD err = GetLastError();
        return err == ERROR_NOT_FOUND ? RPCE_CRED_NOT_FOUND : RPCE_CRED_IO_ERROR;
    }

    size_t len = (size_t)cred->CredentialBlobSize;
    uint8_t *copy = (uint8_t *)malloc(len > 0 ? len : 1);
    if (!copy) {
        CredFree(cred);
        return RPCE_CRED_IO_ERROR;
    }
    if (len > 0 && cred->CredentialBlob) {
        memcpy(copy, cred->CredentialBlob, len);
    }
    CredFree(cred);
    *out_secret = copy;
    *out_len = len;
    return RPCE_CRED_OK;
}

int rpce_cred_delete(const char *target_name) {
    if (!target_name) return RPCE_CRED_INVALID;
    wchar_t wtarget[512];
    if (rpce_cred_utf8_to_wide(target_name, wtarget, 512) <= 0) {
        return RPCE_CRED_INVALID;
    }
    if (CredDeleteW(wtarget, CRED_TYPE_GENERIC, 0)) {
        return RPCE_CRED_OK;
    }
    DWORD err = GetLastError();
    return err == ERROR_NOT_FOUND ? RPCE_CRED_OK : RPCE_CRED_IO_ERROR;
}

void rpce_cred_free_buffer(uint8_t *buffer, size_t len) {
    if (!buffer) return;
    if (len > 0) SecureZeroMemory(buffer, len);
    free(buffer);
}

#else

int rpce_cred_write(const char *target_name, const char *username, const uint8_t *secret, size_t secret_len) {
    (void)target_name;
    (void)username;
    (void)secret;
    (void)secret_len;
    return RPCE_CRED_UNSUP;
}

int rpce_cred_read(const char *target_name, uint8_t **out_secret, size_t *out_len) {
    (void)target_name;
    if (out_secret) *out_secret = NULL;
    if (out_len) *out_len = 0;
    return RPCE_CRED_UNSUP;
}

int rpce_cred_delete(const char *target_name) {
    (void)target_name;
    return RPCE_CRED_UNSUP;
}

void rpce_cred_free_buffer(uint8_t *buffer, size_t len) {
    if (!buffer) return;
    volatile uint8_t *p = buffer;
    for (size_t i = 0; i < len; i++) p[i] = 0;
    free(buffer);
}

#endif
