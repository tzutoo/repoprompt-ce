#include "session_catalog_sqlite.h"

#include <errno.h>
#include <stdlib.h>
#include <string.h>

#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>

static int rpce_utf8_to_wide(const char *utf8, wchar_t *out, int out_cap) {
    if (!utf8 || !out || out_cap <= 0) return 0;
    return MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8, -1, out, out_cap);
}

int rpce_catalog_resolve_directory(const char *path, char *resolved) {
    if (!path || !resolved) return EINVAL;
    wchar_t wide_in[4096];
    if (rpce_utf8_to_wide(path, wide_in, 4096) <= 0) return EINVAL;
    HANDLE handle = CreateFileW(
        wide_in,
        0,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        NULL,
        OPEN_EXISTING,
        FILE_FLAG_BACKUP_SEMANTICS,
        NULL
    );
    if (handle == INVALID_HANDLE_VALUE) {
        return (int)GetLastError();
    }
    wchar_t wide_out[4096];
    DWORD len = GetFinalPathNameByHandleW(handle, wide_out, 4096, FILE_NAME_NORMALIZED | VOLUME_NAME_DOS);
    DWORD err = GetLastError();
    CloseHandle(handle);
    if (len == 0 || len >= 4096) {
        return err ? (int)err : ENAMETOOLONG;
    }
    const wchar_t *clean = wide_out;
    if (wcsncmp(clean, L"\\\\?\\UNC\\", 8) == 0) {
        // Keep UNC prefix normalized as \\server\share
        wchar_t unc_buf[4096];
        unc_buf[0] = L'\\';
        unc_buf[1] = L'\\';
        wcsncpy(unc_buf + 2, clean + 8, 4093);
        unc_buf[4095] = L'\0';
        int bytes = WideCharToMultiByte(CP_UTF8, 0, unc_buf, -1, resolved, PATH_MAX, NULL, NULL);
        return bytes > 0 ? 0 : ENAMETOOLONG;
    }
    if (wcsncmp(clean, L"\\\\?\\", 4) == 0 && len < 260) {
        clean += 4;
    }
    int bytes = WideCharToMultiByte(CP_UTF8, 0, clean, -1, resolved, PATH_MAX, NULL, NULL);
    return bytes > 0 ? 0 : ENAMETOOLONG;
}

int rpce_catalog_create_private(const char *path) {
    if (!path) return EINVAL;
    wchar_t wide_path[4096];
    if (rpce_utf8_to_wide(path, wide_path, 4096) <= 0) return EINVAL;
    HANDLE handle = CreateFileW(
        wide_path,
        GENERIC_WRITE,
        0,
        NULL,
        CREATE_NEW,
        FILE_ATTRIBUTE_NORMAL | FILE_FLAG_OPEN_REPARSE_POINT,
        NULL
    );
    if (handle == INVALID_HANDLE_VALUE) {
        DWORD err = GetLastError();
        return err == ERROR_FILE_EXISTS ? 0 : (int)err;
    }
    CloseHandle(handle);
    return 0;
}
#else
#include <fcntl.h>
#include <unistd.h>

int rpce_catalog_resolve_directory(const char *path, char *resolved) {
    return realpath(path, resolved) == NULL ? errno : 0;
}

int rpce_catalog_create_private(const char *path) {
    int fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600);
    if (fd < 0) return errno == EEXIST ? 0 : errno;
    if (close(fd) < 0) return errno;
    return 0;
}
#endif
