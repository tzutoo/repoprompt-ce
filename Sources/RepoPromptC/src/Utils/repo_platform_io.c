#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE
#endif

#include "repo_platform_io.h"

#include <errno.h>
#include <stdio.h>
#include <string.h>

#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#include <ws2tcpip.h>
#include <afunix.h>
#include <windows.h>
#include <fcntl.h>
#include <io.h>
#include <stdlib.h>
#include <wchar.h>

static int rpce_io_utf8_to_wide(const char *utf8, wchar_t *out, int out_cap) {
    if (!utf8 || !out || out_cap <= 0) return 0;
    return MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8, -1, out, out_cap);
}

int rpce_directory_search_flags(void) {
    // RPCE_O_DIRECTORY (defined below): rpce_open_at maps it to
    // FILE_FLAG_BACKUP_SEMANTICS, without which CreateFileW refuses
    // to open a directory handle on Windows.
    return 0x00200000;
}

static wchar_t *rpce_join_dir_path(int dirfd, const char *utf8_name);
static int rpce_io_map_error(DWORD error);

int rpce_rename_exclusive(int from_dir_fd, const char *from_name, int to_dir_fd, const char *to_name) {
    if (!from_name || !to_name) {
        errno = EINVAL;
        return -1;
    }
    wchar_t *wfrom = rpce_join_dir_path(from_dir_fd, from_name);
    if (!wfrom) return -1;
    wchar_t *wto = rpce_join_dir_path(to_dir_fd, to_name);
    if (!wto) {
        free(wfrom);
        return -1;
    }
    BOOL ok = MoveFileExW(wfrom, wto, MOVEFILE_WRITE_THROUGH);
    DWORD err = ok ? 0 : GetLastError();
    free(wfrom);
    free(wto);
    if (!ok) {
        errno = (err == ERROR_ALREADY_EXISTS || err == ERROR_FILE_EXISTS) ? EEXIST : rpce_io_map_error(err);
        return -1;
    }
    return 0;
}

int rpce_fd_path(int fd, char *buffer, size_t buffer_size) {
    if (!buffer || buffer_size == 0) {
        errno = EINVAL;
        return -1;
    }
    HANDLE handle = (HANDLE)_get_osfhandle(fd);
    if (!handle || handle == INVALID_HANDLE_VALUE) {
        errno = EBADF;
        return -1;
    }
    wchar_t wide_path[4096];
    DWORD length = GetFinalPathNameByHandleW(handle, wide_path, 4096, VOLUME_NAME_DOS);
    if (length == 0 || length >= 4096) {
        errno = rpce_io_map_error(GetLastError());
        return -1;
    }
    const wchar_t *path = wide_path;
    wchar_t result[4096];
    if (path[0] == L'\\' && path[1] == L'\\' && path[2] == L'?' && path[3] == L'\\' &&
        path[4] == L'U' && path[5] == L'N' && path[6] == L'C' && path[7] == L'\\') {
        result[0] = L'\\';
        result[1] = L'\\';
        wcscpy(result + 2, path + 8);
    } else if (path[0] == L'\\' && path[1] == L'\\' && path[2] == L'?' && path[3] == L'\\') {
        wcscpy(result, path + 4);
    } else {
        wcscpy(result, path);
    }
    int needed = WideCharToMultiByte(CP_UTF8, 0, result, -1, NULL, 0, NULL, NULL);
    if (needed <= 0 || (size_t)needed > buffer_size) {
        errno = ENAMETOOLONG;
        return -1;
    }
    if (WideCharToMultiByte(CP_UTF8, 0, result, -1, buffer, needed, NULL, NULL) != needed) {
        errno = EINVAL;
        return -1;
    }
    return needed - 1;
}

int rpce_rename_swap(int from_dir_fd, const char *from_name, int to_dir_fd, const char *to_name) {
    (void)from_dir_fd;
    (void)from_name;
    (void)to_dir_fd;
    (void)to_name;
    errno = ENOTSUP;
    return -1;
}

int rpce_rename_atomic_path(const char *from_path, const char *to_path) {
    if (!from_path || !to_path) return EINVAL;
    wchar_t wfrom[4096], wto[4096];
    if (rpce_io_utf8_to_wide(from_path, wfrom, 4096) <= 0 ||
        rpce_io_utf8_to_wide(to_path, wto, 4096) <= 0) {
        return EINVAL;
    }
    static const DWORD base_delays_ms[5] = {10, 25, 50, 100, 200};
    for (int attempt = 0; attempt <= 5; attempt++) {
        HANDLE h = CreateFileW(
            wfrom,
            DELETE | SYNCHRONIZE,
            FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
            NULL,
            OPEN_EXISTING,
            FILE_FLAG_OPEN_REPARSE_POINT,
            NULL
        );
        if (h != INVALID_HANDLE_VALUE) {
            size_t to_len = wcslen(wto);
            size_t buf_size = sizeof(FILE_RENAME_INFO) + (to_len + 1) * sizeof(wchar_t);
            FILE_RENAME_INFO *info = (FILE_RENAME_INFO *)calloc(1, buf_size);
            if (info) {
                info->Flags = FILE_RENAME_FLAG_REPLACE_IF_EXISTS | FILE_RENAME_FLAG_POSIX_SEMANTICS;
                info->RootDirectory = NULL;
                info->FileNameLength = (DWORD)(to_len * sizeof(wchar_t));
                memcpy(info->FileName, wto, (to_len + 1) * sizeof(wchar_t));
                BOOL ok = SetFileInformationByHandle(h, FileRenameInfoEx, info, (DWORD)buf_size);
                DWORD err = ok ? 0 : GetLastError();
                free(info);
                CloseHandle(h);
                if (ok) return 0;
                if (err != ERROR_SHARING_VIOLATION && err != ERROR_ACCESS_DENIED) {
                    if (MoveFileExW(wfrom, wto, MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
                        return 0;
                    }
                    err = GetLastError();
                    if (err != ERROR_SHARING_VIOLATION && err != ERROR_ACCESS_DENIED) {
                        return (int)err;
                    }
                }
            } else {
                CloseHandle(h);
                return ENOMEM;
            }
        } else {
            DWORD err = GetLastError();
            if (err != ERROR_SHARING_VIOLATION && err != ERROR_ACCESS_DENIED) {
                return (int)err;
            }
        }
        if (attempt < 5) {
            DWORD delay = base_delays_ms[attempt];
            DWORD jitter = (GetTickCount() ^ (DWORD)attempt) % (delay / 2 + 1);
            Sleep(delay + jitter);
        }
    }
    return EACCES;
}

int rpce_open_lock_file(const char *path, rpce_file_handle_t *out_handle) {
    if (!path || !out_handle) return EINVAL;
    wchar_t wpath[4096];
    if (rpce_io_utf8_to_wide(path, wpath, 4096) <= 0) return EINVAL;
    HANDLE h = CreateFileW(
        wpath,
        GENERIC_READ | GENERIC_WRITE,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        NULL,
        OPEN_ALWAYS,
        FILE_ATTRIBUTE_NORMAL | FILE_FLAG_OPEN_REPARSE_POINT,
        NULL
    );
    if (h == INVALID_HANDLE_VALUE) {
        return (int)GetLastError();
    }
    out_handle->raw = (intptr_t)h;
    return 0;
}

int rpce_close_file_handle(rpce_file_handle_t handle) {
    HANDLE h = (HANDLE)handle.raw;
    if (h == INVALID_HANDLE_VALUE || h == NULL) return EBADF;
    return CloseHandle(h) ? 0 : (int)GetLastError();
}

int rpce_file_lock(rpce_file_handle_t handle, bool exclusive, bool non_blocking) {
    HANDLE h = (HANDLE)handle.raw;
    if (h == INVALID_HANDLE_VALUE || h == NULL) return EBADF;
    DWORD flags = (exclusive ? LOCKFILE_EXCLUSIVE_LOCK : 0) | (non_blocking ? LOCKFILE_FAIL_IMMEDIATELY : 0);
    OVERLAPPED ov0 = {0};
    ov0.Offset = 0;
    if (exclusive) {
        if (!LockFileEx(h, flags, 0, 1, 0, &ov0)) {
            DWORD err = GetLastError();
            return err == ERROR_LOCK_VIOLATION ? EWOULDBLOCK : (int)err;
        }
        OVERLAPPED ov1 = {0};
        ov1.Offset = 1;
        if (!LockFileEx(h, flags, 0, 1, 0, &ov1)) {
            DWORD err = GetLastError();
            UnlockFileEx(h, 0, 1, 0, &ov0);
            return err == ERROR_LOCK_VIOLATION ? EWOULDBLOCK : (int)err;
        }
        return 0;
    } else {
        OVERLAPPED ov1 = {0};
        ov1.Offset = 1;
        if (!LockFileEx(h, flags, 0, 1, 0, &ov1)) {
            DWORD err = GetLastError();
            return err == ERROR_LOCK_VIOLATION ? EWOULDBLOCK : (int)err;
        }
        return 0;
    }
}

int rpce_file_lock_downgrade_to_shared(rpce_file_handle_t handle, bool non_blocking) {
    HANDLE h = (HANDLE)handle.raw;
    if (h == INVALID_HANDLE_VALUE || h == NULL) return EBADF;
    // Two-byte-offset downgrade: unlock exclusive byte 1, re-lock shared byte 1 while holding exclusive byte 0,
    // then unlock exclusive byte 0 so no competing exclusive writer can sneak in before shared lock is held.
    OVERLAPPED ov0 = {0};
    ov0.Offset = 0;
    OVERLAPPED ov1 = {0};
    ov1.Offset = 1;
    UnlockFileEx(h, 0, 1, 0, &ov1);
    DWORD flags = non_blocking ? LOCKFILE_FAIL_IMMEDIATELY : 0;
    if (!LockFileEx(h, flags, 0, 1, 0, &ov1)) {
        DWORD err = GetLastError();
        return err == ERROR_LOCK_VIOLATION ? EWOULDBLOCK : (int)err;
    }
    UnlockFileEx(h, 0, 1, 0, &ov0);
    return 0;
}

int rpce_file_unlock(rpce_file_handle_t handle) {
    HANDLE h = (HANDLE)handle.raw;
    if (h == INVALID_HANDLE_VALUE || h == NULL) return EBADF;
    OVERLAPPED ov0 = {0};
    ov0.Offset = 0;
    OVERLAPPED ov1 = {0};
    ov1.Offset = 1;
    UnlockFileEx(h, 0, 1, 0, &ov0);
    UnlockFileEx(h, 0, 1, 0, &ov1);
    return 0;
}

intptr_t rpce_write_no_sigpipe(int fd, const void *buffer, size_t count) {
    if (count > 0x7FFFFFFFu) count = 0x7FFFFFFFu;
    return (intptr_t)_write(fd, buffer, (unsigned int)count);
}

int rpce_try_lock_stderr(void) {
    _lock_file(stderr);
    return 0;
}

void rpce_unlock_stderr(void) {
    _unlock_file(stderr);
}

int rpce_filesystem_available_bytes(const char *path, uint64_t *out_bytes) {
    if (!path || !out_bytes) return EINVAL;
    wchar_t wpath[4096];
    if (rpce_io_utf8_to_wide(path, wpath, 4096) <= 0) return EINVAL;
    ULARGE_INTEGER free_avail;
    if (!GetDiskFreeSpaceExW(wpath, &free_avail, NULL, NULL)) {
        return (int)GetLastError();
    }
    *out_bytes = (uint64_t)free_avail.QuadPart;
    return 0;
}

int rpce_filesystem_reflink_candidate(const char *path) {
    if (!path) return -1;
    wchar_t wpath[4096], root[4096], fs_name[64];
    if (rpce_io_utf8_to_wide(path, wpath, 4096) <= 0) return -1;
    if (!GetVolumePathNameW(wpath, root, 4096)) return -1;
    if (!GetVolumeInformationW(root, NULL, 0, NULL, NULL, NULL, fs_name, 64)) return -1;
    return _wcsicmp(fs_name, L"ReFS") == 0 ? 1 : 0;
}

int rpce_clone_file_path(const char *src_path, const char *dst_path) {
    if (!src_path || !dst_path) return EINVAL;
    wchar_t wsrc[4096], wdst[4096];
    if (rpce_io_utf8_to_wide(src_path, wsrc, 4096) <= 0 ||
        rpce_io_utf8_to_wide(dst_path, wdst, 4096) <= 0) {
        return EINVAL;
    }
    COPYFILE2_EXTENDED_PARAMETERS params = {0};
    params.dwSize = sizeof(params);
    params.dwCopyFlags = COPY_FILE_FAIL_IF_EXISTS;
    HRESULT hr = CopyFile2(wsrc, wdst, &params);
    return SUCCEEDED(hr) ? 0 : EIO;
}

int rpce_clone_file_fd_at(int src_fd, int dst_dir_fd, const char *dst_name, uint32_t flags) {
    (void)src_fd;
    (void)dst_dir_fd;
    (void)dst_name;
    (void)flags;
    return ENOTSUP;
}

/* ---- POSIX-flavored fd-relative operations for the domain runtime ---- */

#define RPCE_O_NOFOLLOW 0x00100000
#define RPCE_O_DIRECTORY 0x00200000
/* Swift PlatformPOSIXCompat shims mirror this toolchain's <errno.h> ELOOP
   value (114) on Windows; only fall back when the header omits it. */
#ifndef ELOOP
#define ELOOP 40
#endif
#ifndef O_ACCMODE
/* MSVC <fcntl.h> omits O_ACCMODE; access-mode bits occupy the low two bits. */
#define O_ACCMODE 3
#endif

static int rpce_io_map_error(DWORD error) {
    switch (error) {
    case ERROR_FILE_NOT_FOUND:
    case ERROR_PATH_NOT_FOUND:
    case ERROR_DIRECTORY:
    case ERROR_MOD_NOT_FOUND:
        return ENOENT;
    case ERROR_ACCESS_DENIED:
        return EACCES;
    case ERROR_INVALID_HANDLE:
        return EBADF;
    case ERROR_INVALID_PARAMETER:
        return EINVAL;
    case ERROR_NOT_ENOUGH_MEMORY:
    case ERROR_OUTOFMEMORY:
        return ENOMEM;
    case ERROR_ALREADY_EXISTS:
    case ERROR_FILE_EXISTS:
        return EEXIST;
    case ERROR_SHARING_VIOLATION:
    case ERROR_LOCK_VIOLATION:
        return EBUSY;
    case ERROR_TOO_MANY_LINKS:
        return ELOOP;
    default:
        return EIO;
    }
}

static void rpce_filetime_to_timespec(FILETIME value, int64_t *sec, int64_t *nsec) {
    ULARGE_INTEGER ticks;
    ticks.LowPart = value.dwLowDateTime;
    ticks.HighPart = value.dwHighDateTime;
    uint64_t total_100ns = ticks.QuadPart;
    *sec = (int64_t)(total_100ns / 10000000ULL) - 11644473600LL;
    *nsec = (int64_t)(total_100ns % 10000000ULL) * 100;
}

static void rpce_fill_stat(const BY_HANDLE_FILE_INFORMATION *info, rpce_stat_t *out) {
    memset(out, 0, sizeof(*out));
    uint32_t type;
    uint32_t perms;
    if (info->dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) {
        type = 0xA000;
        perms = 0777;
    } else if (info->dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) {
        type = 0x4000;
        perms = 0700;
    } else {
        type = 0x8000;
        perms = 0600;
    }
    out->st_mode = type | perms;
    out->st_uid = 0;
    out->st_gid = 0;
    out->st_size = (int64_t)(((uint64_t)info->nFileSizeHigh << 32) | info->nFileSizeLow);
    rpce_filetime_to_timespec(info->ftLastWriteTime, &out->st_mtim.tv_sec, &out->st_mtim.tv_nsec);
    rpce_filetime_to_timespec(info->ftCreationTime, &out->st_ctim.tv_sec, &out->st_ctim.tv_nsec);
    out->st_ino = ((uint64_t)info->nFileIndexHigh << 32) | info->nFileIndexLow;
    out->st_dev = info->dwVolumeSerialNumber;
    out->st_nlink = info->nNumberOfLinks;
}

static int rpce_stat_handle(HANDLE handle, rpce_stat_t *out) {
    BY_HANDLE_FILE_INFORMATION info;
    if (!GetFileInformationByHandle(handle, &info)) {
        errno = rpce_io_map_error(GetLastError());
        return -1;
    }
    rpce_fill_stat(&info, out);
    return 0;
}

/* Resolves dirfd+name to a malloc'd wide path (dirfd < 0 = name as-is).
   Absolute names win outright, mirroring openat semantics closely enough
   for this layer's fences, which always pass relative names. */
static wchar_t *rpce_join_dir_path_inner(int dirfd, const char *utf8_name) {
    if (!utf8_name) {
        errno = EINVAL;
        return NULL;
    }
    wchar_t wide_name[4096];
    if (rpce_io_utf8_to_wide(utf8_name, wide_name, 4096) <= 0) {
        errno = EINVAL;
        return NULL;
    }
    if (wide_name[0] == L'\\' || wide_name[0] == L'/' || (wide_name[0] && wide_name[1] == L':')) {
        return _wcsdup(wide_name);
    }
    if (dirfd < 0) {
        return _wcsdup(wide_name);
    }
    HANDLE dir_handle = (HANDLE)_get_osfhandle(dirfd);
    if (!dir_handle || dir_handle == INVALID_HANDLE_VALUE) {
        errno = EBADF;
        return NULL;
    }
    wchar_t dir_path[4096];
    DWORD length = GetFinalPathNameByHandleW(dir_handle, dir_path, 4096, VOLUME_NAME_DOS);
    if (length == 0 || length >= 4096) {
        errno = EIO;
        return NULL;
    }
    const wchar_t *dir = dir_path;
    if (dir[0] == L'\\' && dir[1] == L'\\' && dir[2] == L'?' && dir[3] == L'\\') {
        dir += 4;
    } else if (dir[0] == L'\\' && dir[1] == L'\\' && dir[2] == L'?' && dir[3] == L'?' && dir[4] == L'\\') {
        dir += 4;
    }
    size_t need = wcslen(dir) + 1 + wcslen(wide_name) + 1;
    wchar_t *joined = (wchar_t *)malloc(need * sizeof(wchar_t));
    if (!joined) {
        errno = ENOMEM;
        return NULL;
    }
    wcscpy(joined, dir);
    size_t dir_length = wcslen(joined);
    if (dir_length == 0 || joined[dir_length - 1] != L'\\') {
        wcscat(joined, L"\\");
    }
    wcscat(joined, wide_name);
    return joined;
}

/* Long paths (>= 240 wide chars) are returned in verbatim form
   (\\?\ prefix, backslashes only) so CreateFileW and friends are
   not limited by MAX_PATH (260). Verbatim paths skip Win32
   normalization, so only absolute drive/UNC paths qualify.
   Run 51547700771: OracleGroup temp paths reached ~299 chars
   and failed with ERROR_PATH_NOT_FOUND (temp_open_failed_2). */
static wchar_t *rpce_join_dir_path(int dirfd, const char *utf8_name) {
    wchar_t *joined = rpce_join_dir_path_inner(dirfd, utf8_name);
    if (!joined) return NULL;
    size_t length = wcslen(joined);
    if (length < 240) return joined;
    if (length >= 4 && joined[0] == L'\\' && joined[1] == L'\\' && joined[2] == L'?' && joined[3] == L'\\') {
        return joined;
    }
    int is_unc = joined[0] == L'\\' && joined[1] == L'\\';
    int is_drive = joined[0] && joined[1] == L':' && (joined[2] == L'\\' || joined[2] == L'/');
    if (!is_unc && !is_drive) return joined;
    const wchar_t *prefix = is_unc ? L"\\\\?\\UNC\\" : L"\\\\?\\";
    const wchar_t *body = is_unc ? joined + 2 : joined;
    size_t prefix_length = wcslen(prefix);
    wchar_t *verbatim = (wchar_t *)malloc((prefix_length + wcslen(body) + 1) * sizeof(wchar_t));
    if (!verbatim) return joined;
    wcscpy(verbatim, prefix);
    wcscpy(verbatim + prefix_length, body);
    for (size_t i = prefix_length; verbatim[i]; i++) {
        if (verbatim[i] == L'/') verbatim[i] = L'\\';
    }
    free(joined);
    return verbatim;
}

typedef struct rpce_reparse_data {
    DWORD ReparseTag;
    WORD ReparseDataLength;
    WORD Reserved;
    WORD SubstituteNameOffset;
    WORD SubstituteNameLength;
    WORD PrintNameOffset;
    WORD PrintNameLength;
    DWORD Flags;
    WCHAR PathBuffer[1];
} rpce_reparse_data_t;

#ifndef IO_REPARSE_TAG_MOUNT_POINT
#define IO_REPARSE_TAG_MOUNT_POINT 0xA0000003
#endif
#ifndef IO_REPARSE_TAG_SYMLINK
#define IO_REPARSE_TAG_SYMLINK 0xA000000C
#endif
/* FSCTL_GET_REPARSE_POINT (winioctl.h is not pulled in under LEAN_AND_MEAN). */
#define RPCE_FSCTL_GET_REPARSE_POINT 0x000900A8

/* CreateFileW on a symlink loop fails with an unmapped Win32 error that
   rpce_io_map_error collapses to EIO, while POSIX stat fails with ELOOP.
   Walk the final component's reparse chain by file identity: revisiting a
   link, or exceeding the POSIX-style 40-hop traversal bound, is a loop.
   Intermediate-component loops are not detected here. */
static int rpce_wide_path_is_symlink_loop(const wchar_t *wide_path) {
    wchar_t current[4096];
    if (wcslen(wide_path) >= 4096) return 0;
    wcscpy(current, wide_path);
    DWORD seen_volumes[40];
    ULONGLONG seen_indexes[40];
    int seen_count = 0;
    for (int hop = 0; hop <= 40; hop++) {
        HANDLE handle = CreateFileW(current, 0, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                                    NULL, OPEN_EXISTING,
                                    FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_BACKUP_SEMANTICS, NULL);
        if (handle == INVALID_HANDLE_VALUE) return 0;
        BY_HANDLE_FILE_INFORMATION info;
        if (!GetFileInformationByHandle(handle, &info) ||
            !(info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT)) {
            CloseHandle(handle);
            return 0;
        }
        ULONGLONG file_index = ((ULONGLONG)info.nFileIndexHigh << 32) | info.nFileIndexLow;
        for (int i = 0; i < seen_count; i++) {
            if (seen_volumes[i] == info.dwVolumeSerialNumber && seen_indexes[i] == file_index) {
                CloseHandle(handle);
                return 1;
            }
        }
        if (seen_count < 40) {
            seen_volumes[seen_count] = info.dwVolumeSerialNumber;
            seen_indexes[seen_count] = file_index;
            seen_count++;
        }
        if (hop == 40) {
            CloseHandle(handle);
            return 1;
        }
        wchar_t buffer[16384];
        DWORD bytes = 0;
        BOOL ok = DeviceIoControl(handle, RPCE_FSCTL_GET_REPARSE_POINT, NULL, 0,
                                  buffer, sizeof(buffer), &bytes, NULL);
        CloseHandle(handle);
        if (!ok || bytes < sizeof(rpce_reparse_data_t)) return 0;
        rpce_reparse_data_t *reparse = (rpce_reparse_data_t *)buffer;
        if (reparse->ReparseTag != IO_REPARSE_TAG_SYMLINK &&
            reparse->ReparseTag != IO_REPARSE_TAG_MOUNT_POINT) {
            return 0;
        }
        if ((const char *)reparse->PathBuffer + reparse->SubstituteNameOffset + reparse->SubstituteNameLength >
            (const char *)buffer + bytes) {
            return 0;
        }
        const WCHAR *substitute = (const WCHAR *)((const char *)reparse->PathBuffer + reparse->SubstituteNameOffset);
        size_t substitute_len = reparse->SubstituteNameLength / sizeof(WCHAR);
        if (substitute_len >= 4096) return 0;
        wchar_t target[4096];
        memcpy(target, substitute, substitute_len * sizeof(WCHAR));
        target[substitute_len] = L'\0';
        const wchar_t *body = target;
        if (body[0] == L'\\' && body[1] == L'?' && body[2] == L'?' && body[3] == L'\\') {
            body += 4;
        }
        wchar_t next[4096];
        if ((body[0] != L'\0' && body[1] == L':') || (body[0] == L'\\' && body[1] == L'\\')) {
            if (wcslen(body) >= 4096) return 0;
            wcscpy(next, body);
        } else if (body[0] == L'\\') {
            size_t prefix_len = 0;
            if (current[0] == L'\\' && current[1] == L'\\' && current[2] == L'?' && current[3] == L'\\' &&
                current[4] != L'\0' && current[5] == L':') {
                prefix_len = 6;
            } else if (current[0] != L'\0' && current[1] == L':') {
                prefix_len = 2;
            } else {
                return 0;
            }
            if (prefix_len + wcslen(body) >= 4096) return 0;
            memcpy(next, current, prefix_len * sizeof(WCHAR));
            wcscpy(next + prefix_len, body);
        } else {
            wchar_t *slash = wcsrchr(current, L'\\');
            wchar_t *forward = wcsrchr(current, L'/');
            if (forward != NULL && (slash == NULL || forward > slash)) slash = forward;
            if (slash == NULL) return 0;
            size_t dir_len = (size_t)(slash - current);
            if (dir_len + 1 + wcslen(body) >= 4096) return 0;
            memcpy(next, current, dir_len * sizeof(WCHAR));
            next[dir_len] = L'\\';
            wcscpy(next + dir_len + 1, body);
        }
        wcscpy(current, next);
    }
    return 1;
}

static int rpce_stat_wide(const wchar_t *wide_path, int follow, rpce_stat_t *out) {
    DWORD flags = FILE_FLAG_BACKUP_SEMANTICS | (follow ? 0 : FILE_FLAG_OPEN_REPARSE_POINT);
    HANDLE handle = CreateFileW(wide_path, 0, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                                NULL, OPEN_EXISTING, flags, NULL);
    if (handle == INVALID_HANDLE_VALUE) {
        int mapped = rpce_io_map_error(GetLastError());
        if (follow && rpce_wide_path_is_symlink_loop(wide_path)) {
            errno = ELOOP;
        } else {
            errno = mapped;
        }
        return -1;
    }
    int result = rpce_stat_handle(handle, out);
    CloseHandle(handle);
    return result;
}

int rpce_stat_path(const char *path, rpce_stat_t *out) {
    if (!path || !out) {
        errno = EINVAL;
        return -1;
    }
    wchar_t *joined = rpce_join_dir_path(-1, path);
    if (!joined) return -1;
    int result = rpce_stat_wide(joined, 1, out);
    free(joined);
    return result;
}

int rpce_lstat_path(const char *path, rpce_stat_t *out) {
    if (!path || !out) {
        errno = EINVAL;
        return -1;
    }
    wchar_t *joined = rpce_join_dir_path(-1, path);
    if (!joined) return -1;
    int result = rpce_stat_wide(joined, 0, out);
    free(joined);
    return result;
}

int rpce_fstat_fd(int fd, rpce_stat_t *out) {
    if (!out) {
        errno = EINVAL;
        return -1;
    }
    HANDLE handle = (HANDLE)_get_osfhandle(fd);
    if (!handle || handle == INVALID_HANDLE_VALUE) {
        errno = EBADF;
        return -1;
    }
    return rpce_stat_handle(handle, out);
}

int rpce_fstatat_fd(int dirfd, const char *path, int follow_symlinks, rpce_stat_t *out) {
    if (!path || !out) {
        errno = EINVAL;
        return -1;
    }
    wchar_t *joined = rpce_join_dir_path(dirfd, path);
    if (!joined) return -1;
    int result = rpce_stat_wide(joined, follow_symlinks != 0, out);
    free(joined);
    return result;
}

int rpce_open_at(int dirfd, const char *path, int oflags, uint32_t mode) {
    (void)mode;
    wchar_t *full_path = rpce_join_dir_path(dirfd, path);
    if (!full_path) return -1;
    DWORD access = GENERIC_READ;
    if ((oflags & O_ACCMODE) == O_WRONLY) {
        access = GENERIC_WRITE;
    } else if ((oflags & O_ACCMODE) == O_RDWR) {
        access = GENERIC_READ | GENERIC_WRITE;
    }
    DWORD disposition = OPEN_EXISTING;
    if (oflags & O_CREAT) {
        disposition = (oflags & O_EXCL) ? CREATE_NEW : ((oflags & O_TRUNC) ? CREATE_ALWAYS : OPEN_ALWAYS);
    } else if (oflags & O_TRUNC) {
        disposition = TRUNCATE_EXISTING;
    }
    DWORD flags = FILE_ATTRIBUTE_NORMAL;
    if (oflags & RPCE_O_DIRECTORY) flags |= FILE_FLAG_BACKUP_SEMANTICS;
    if (oflags & RPCE_O_NOFOLLOW) flags |= FILE_FLAG_OPEN_REPARSE_POINT;
    HANDLE handle = CreateFileW(full_path, access,
                                FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                                NULL, disposition, flags, NULL);
    if (handle == INVALID_HANDLE_VALUE && access == GENERIC_READ &&
        !(flags & FILE_FLAG_BACKUP_SEMANTICS)) {
        /* POSIX open(dir, O_RDONLY) succeeds; CreateFileW refuses directory
           handles without FILE_FLAG_BACKUP_SEMANTICS. Retry read-only opens
           only, so write-mode opens of directories keep failing. */
        handle = CreateFileW(full_path, access,
                             FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                             NULL, disposition, flags | FILE_FLAG_BACKUP_SEMANTICS, NULL);
    }
    DWORD create_error = handle == INVALID_HANDLE_VALUE ? GetLastError() : 0;
    free(full_path);
    if (handle == INVALID_HANDLE_VALUE) {
        errno = rpce_io_map_error(create_error);
        return -1;
    }
    if ((oflags & RPCE_O_NOFOLLOW) || (oflags & RPCE_O_DIRECTORY)) {
        BY_HANDLE_FILE_INFORMATION info;
        if (GetFileInformationByHandle(handle, &info)) {
            if ((oflags & RPCE_O_NOFOLLOW) && (info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT)) {
                CloseHandle(handle);
                errno = ELOOP;
                return -1;
            }
            if ((oflags & RPCE_O_DIRECTORY) && !(info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) {
                CloseHandle(handle);
                errno = ENOTDIR;
                return -1;
            }
        }
    }
    int osf_flags = _O_BINARY | ((oflags & O_APPEND) ? _O_APPEND : 0);
    int fd = _open_osfhandle((intptr_t)handle, osf_flags);
    if (fd < 0) {
        CloseHandle(handle);
        errno = EBADF;
        return -1;
    }
    return fd;
}

int rpce_unlink_at(int dirfd, const char *path, int flags) {
    wchar_t *full_path = rpce_join_dir_path(dirfd, path);
    if (!full_path) return -1;
    BOOL ok = (flags & 0x200) ? RemoveDirectoryW(full_path) : DeleteFileW(full_path);
    DWORD error = ok ? 0 : GetLastError();
    free(full_path);
    if (!ok) {
        errno = rpce_io_map_error(error);
        return -1;
    }
    return 0;
}

int rpce_mkdir_at(int dirfd, const char *path, uint32_t mode) {
    (void)mode;
    wchar_t *full_path = rpce_join_dir_path(dirfd, path);
    if (!full_path) return -1;
    BOOL ok = CreateDirectoryW(full_path, NULL);
    DWORD error = ok ? 0 : GetLastError();
    free(full_path);
    if (!ok) {
        errno = rpce_io_map_error(error);
        return -1;
    }
    return 0;
}

int rpce_rename_at(int from_dirfd, const char *from_name, int to_dirfd, const char *to_name) {
    wchar_t *from_path = rpce_join_dir_path(from_dirfd, from_name);
    if (!from_path) return -1;
    wchar_t *to_path = rpce_join_dir_path(to_dirfd, to_name);
    if (!to_path) {
        free(from_path);
        return -1;
    }
    BOOL ok = MoveFileExW(from_path, to_path, MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH);
    DWORD error = ok ? 0 : GetLastError();
    free(from_path);
    free(to_path);
    if (!ok) {
        errno = rpce_io_map_error(error);
        return -1;
    }
    return 0;
}

int rpce_flock_fd(int fd, int operation) {
    HANDLE handle = (HANDLE)_get_osfhandle(fd);
    if (!handle || handle == INVALID_HANDLE_VALUE) {
        errno = EBADF;
        return -1;
    }
    OVERLAPPED overlapped;
    ZeroMemory(&overlapped, sizeof(overlapped));
    if (operation & 8) { /* LOCK_UN */
        if (UnlockFileEx(handle, 0, MAXDWORD, MAXDWORD, &overlapped)) return 0;
        errno = rpce_io_map_error(GetLastError());
        return -1;
    }
    DWORD flags = 0;
    if (operation & 2) flags |= LOCKFILE_EXCLUSIVE_LOCK; /* LOCK_EX */
    if (operation & 4) flags |= LOCKFILE_FAIL_IMMEDIATELY; /* LOCK_NB */
    if (LockFileEx(handle, flags, 0, MAXDWORD, MAXDWORD, &overlapped)) return 0;
    DWORD error = GetLastError();
    errno = error == ERROR_LOCK_VIOLATION ? EWOULDBLOCK : rpce_io_map_error(error);
    return -1;
}

int rpce_fsync_fd(int fd) {
    HANDLE handle = (HANDLE)_get_osfhandle(fd);
    if (!handle || handle == INVALID_HANDLE_VALUE) {
        errno = EBADF;
        return -1;
    }
    // FlushFileBuffers refuses directory handles; there is no Windows
    // equivalent for directory-entry durability, so treat it as a
    // successful no-op like other cross-platform fsync-on-directory
    // shims do. Callers fsync files for data durability.
    BY_HANDLE_FILE_INFORMATION info;
    if (GetFileInformationByHandle(handle, &info) &&
        (info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) {
        return 0;
    }
    if (FlushFileBuffers(handle)) return 0;
    DWORD flush_error = GetLastError();
    if (flush_error == ERROR_ACCESS_DENIED) {
        // Read-only handles cannot flush, but POSIX fsync works on
        // O_RDONLY descriptors. Flush through a temporary write
        // handle to the same file instead.
        wchar_t wide_path[4096];
        DWORD length = GetFinalPathNameByHandleW(handle, wide_path, 4096, VOLUME_NAME_DOS);
        if (length > 0 && length < 4096) {
            HANDLE write_handle = CreateFileW(wide_path, GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                                              NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
            if (write_handle != INVALID_HANDLE_VALUE) {
                BOOL flushed = FlushFileBuffers(write_handle);
                DWORD write_error = GetLastError();
                CloseHandle(write_handle);
                if (flushed) return 0;
                errno = rpce_io_map_error(write_error);
                return -1;
            }
        }
    }
    errno = rpce_io_map_error(flush_error);
    return -1;
}

int rpce_fchmod_fd(int fd, uint32_t mode) {
    (void)fd;
    (void)mode;
    return 0;
}

int rpce_ftruncate_fd(int fd, int64_t length) {
    HANDLE handle = (HANDLE)_get_osfhandle(fd);
    if (!handle || handle == INVALID_HANDLE_VALUE) {
        errno = EBADF;
        return -1;
    }
    LARGE_INTEGER position;
    LARGE_INTEGER saved;
    LARGE_INTEGER zero;
    zero.QuadPart = 0;
    if (!SetFilePointerEx(handle, zero, &saved, FILE_CURRENT)) {
        errno = rpce_io_map_error(GetLastError());
        return -1;
    }
    position.QuadPart = length;
    if (!SetFilePointerEx(handle, position, NULL, FILE_BEGIN) || !SetEndOfFile(handle) ||
        !SetFilePointerEx(handle, saved, NULL, FILE_BEGIN)) {
        errno = rpce_io_map_error(GetLastError());
        return -1;
    }
    return 0;
}

int64_t rpce_pread_fd(int fd, void *buffer, size_t count, int64_t offset) {
    // Handles here are not opened FILE_FLAG_OVERLAPPED, so an
    // OVERLAPPED struct is ignored by ReadFile/WriteFile and reads
    // would start at the current position instead of offset
    // (corrupting checksum-verified re-reads). Seek with the CRT,
    // restoring the original position afterwards: POSIX pread does
    // not move the shared file position, and callers rely on a
    // following sequential read starting where it left off.
    int64_t saved = _lseeki64(fd, 0, SEEK_CUR);
    if (_lseeki64(fd, offset, SEEK_SET) == -1) return -1;
    int64_t total = 0;
    int failed = 0;
    while (total < (int64_t)count) {
        size_t remaining = count - (size_t)total;
        unsigned request = remaining > 0x3fffffff ? 0x3fffffff : (unsigned)remaining;
        int result = _read(fd, (char *)buffer + total, request);
        if (result < 0) {
            failed = 1;
            break;
        }
        if (result == 0) break;
        total += result;
    }
    if (saved >= 0) _lseeki64(fd, saved, SEEK_SET);
    if (failed && total == 0) return -1;
    return total;
}

int64_t rpce_pwrite_fd(int fd, const void *buffer, size_t count, int64_t offset) {
    int64_t saved = _lseeki64(fd, 0, SEEK_CUR);
    if (_lseeki64(fd, offset, SEEK_SET) == -1) return -1;
    int64_t total = 0;
    while (total < (int64_t)count) {
        size_t remaining = count - (size_t)total;
        unsigned request = remaining > 0x3fffffff ? 0x3fffffff : (unsigned)remaining;
        int result = _write(fd, (const char *)buffer + total, request);
        if (result <= 0) break;
        total += result;
    }
    if (saved >= 0) _lseeki64(fd, saved, SEEK_SET);
    return total;
}

int rpce_dup_cloexec(int fd) {
    /* CRT _dup faults on _open_osfhandle pipe fds in the Windows test
       bundle (bisect-verified); duplicate the OS handle directly. */
    HANDLE handle = (HANDLE)_get_osfhandle(fd);
    if (handle == INVALID_HANDLE_VALUE) {
        errno = EBADF;
        return -1;
    }
    HANDLE duplicated_handle = NULL;
    if (!DuplicateHandle(GetCurrentProcess(), handle, GetCurrentProcess(),
                         &duplicated_handle, 0, FALSE, DUPLICATE_SAME_ACCESS)) {
        errno = rpce_io_map_error(GetLastError());
        return -1;
    }
    int duplicated = _open_osfhandle((intptr_t)duplicated_handle, _O_BINARY);
    if (duplicated < 0) {
        CloseHandle(duplicated_handle);
        errno = EBADF;
        return -1;
    }
    return duplicated;
}

char **rpce_list_dir_names(int dirfd, size_t *out_count) {
    if (!out_count) {
        errno = EINVAL;
        return NULL;
    }
    *out_count = 0;
    wchar_t *dir_path = rpce_join_dir_path(dirfd, ".");
    if (!dir_path) return NULL;
    size_t dir_length = wcslen(dir_path);
    wchar_t *pattern = (wchar_t *)malloc((dir_length + 3) * sizeof(wchar_t));
    if (!pattern) {
        free(dir_path);
        errno = ENOMEM;
        return NULL;
    }
    wcscpy(pattern, dir_path);
    free(dir_path);
    if (pattern[dir_length - 1] != L'\\') {
        wcscat(pattern, L"\\");
    }
    wcscat(pattern, L"*");

    WIN32_FIND_DATAW find_data;
    HANDLE search = FindFirstFileW(pattern, &find_data);
    free(pattern);
    if (search == INVALID_HANDLE_VALUE) {
        errno = rpce_io_map_error(GetLastError());
        return NULL;
    }
    char **names = NULL;
    size_t count = 0;
    size_t capacity = 0;
    int failed = 0;
    do {
        if (find_data.cFileName[0] == L'\0') continue;
        int needed = WideCharToMultiByte(CP_UTF8, 0, find_data.cFileName, -1, NULL, 0, NULL, NULL);
        if (needed <= 0) {
            failed = 1;
            break;
        }
        char *utf8 = (char *)malloc((size_t)needed);
        if (!utf8) {
            failed = 1;
            break;
        }
        if (WideCharToMultiByte(CP_UTF8, 0, find_data.cFileName, -1, utf8, needed, NULL, NULL) != needed) {
            free(utf8);
            failed = 1;
            break;
        }
        if (count == capacity) {
            size_t grown = capacity ? capacity * 2 : 16;
            char **grown_list = (char **)realloc(names, grown * sizeof(char *));
            if (!grown_list) {
                free(utf8);
                failed = 1;
                break;
            }
            names = grown_list;
            capacity = grown;
        }
        names[count++] = utf8;
    } while (FindNextFileW(search, &find_data));
    DWORD find_error = GetLastError();
    FindClose(search);
    if (failed || (count == 0 && find_error != ERROR_NO_MORE_FILES)) {
        rpce_free_string_list(names, count);
        errno = failed ? ENOMEM : rpce_io_map_error(find_error);
        return NULL;
    }
    if (!names) {
        names = (char **)malloc(sizeof(char *));
        if (!names) {
            errno = ENOMEM;
            return NULL;
        }
    }
    *out_count = count;
    return names;
}

void rpce_free_string_list(char **list, size_t count) {
    if (!list) return;
    for (size_t i = 0; i < count; i++) {
        free(list[i]);
    }
    free(list);
}

int rpce_access_path(const char *path, int mode) {
    if (!path) {
        errno = EINVAL;
        return -1;
    }
    wchar_t wide_path[4096];
    if (rpce_io_utf8_to_wide(path, wide_path, 4096) <= 0) {
        errno = EINVAL;
        return -1;
    }
    DWORD attributes = GetFileAttributesW(wide_path);
    if (attributes == INVALID_FILE_ATTRIBUTES) {
        errno = rpce_io_map_error(GetLastError());
        return -1;
    }
    if (mode == 2 && (attributes & FILE_ATTRIBUTE_READONLY)) { /* W_OK */
        errno = EACCES;
        return -1;
    }
    return 0;
}

int64_t rpce_readlink_path(const char *path, char *buffer, size_t capacity) {
    if (!path || !buffer || capacity == 0) {
        errno = EINVAL;
        return -1;
    }
    wchar_t wide_path[4096];
    if (rpce_io_utf8_to_wide(path, wide_path, 4096) <= 0) {
        errno = EINVAL;
        return -1;
    }
    HANDLE handle = CreateFileW(wide_path, 0, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                                NULL, OPEN_EXISTING,
                                FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_BACKUP_SEMANTICS, NULL);
    if (handle == INVALID_HANDLE_VALUE) {
        errno = rpce_io_map_error(GetLastError());
        return -1;
    }
    BY_HANDLE_FILE_INFORMATION info;
    if (!GetFileInformationByHandle(handle, &info) ||
        !(info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT)) {
        CloseHandle(handle);
        errno = EINVAL;
        return -1;
    }
    wchar_t target[4096];
    DWORD length = GetFinalPathNameByHandleW(handle, target, 4096, VOLUME_NAME_DOS);
    CloseHandle(handle);
    if (length == 0 || length >= 4096) {
        errno = EIO;
        return -1;
    }
    const wchar_t *target_path = target;
    if (target_path[0] == L'\\' && target_path[1] == L'\\' && target_path[2] == L'?' && target_path[3] == L'\\') {
        target_path += 4;
    }
    int needed = WideCharToMultiByte(CP_UTF8, 0, target_path, -1, NULL, 0, NULL, NULL);
    if (needed <= 0) {
        errno = EIO;
        return -1;
    }
    size_t to_copy = (size_t)needed - 1;
    if (to_copy > capacity) to_copy = capacity;
    int written = WideCharToMultiByte(CP_UTF8, 0, target_path, -1, buffer, (int)to_copy, NULL, NULL);
    if (written <= 0) {
        errno = EIO;
        return -1;
    }
    return (int64_t)written > (int64_t)capacity ? (int64_t)capacity : (int64_t)written;
}

uint32_t rpce_current_uid(void) {
    return 0;
}

/* Socketpair descriptors wrap SOCKET handles in CRT fds; ReadFile/WriteFile
   and PeekNamedPipe do not operate on sockets, so fd I/O must dispatch to
   recv/send/WSAPoll for them. */
static bool rpce_handle_is_socket(HANDLE handle) {
    int type = 0;
    int len = sizeof(type);
    return getsockopt((SOCKET)handle, SOL_SOCKET, SO_TYPE, (char *)&type, &len) == 0;
}

static int rpce_map_wsa_error(int wsa_error) {
    switch (wsa_error) {
    case WSAEWOULDBLOCK:
        return EAGAIN;
    case WSAEINTR:
        return EINTR;
    case WSAECONNRESET:
        return ECONNRESET;
    case WSAENOTCONN:
        return ENOTCONN;
    case WSAESHUTDOWN:
        return EPIPE;
    default:
        return EIO;
    }
}

static void rpce_diag_poll_log(const char *where, int fd, long code, long aux);

int64_t rpce_write_fd(int fd, const void *buffer, size_t count) {
    if (fd < 0) {
        rpce_diag_poll_log("write-negative-fd", fd, (long)count, 0);
        errno = EBADF;
        return -1;
    }
    HANDLE handle = (HANDLE)_get_osfhandle(fd);
    if (handle == INVALID_HANDLE_VALUE) {
        rpce_diag_poll_log("write-invalid-handle", fd, (long)count, 0);
        errno = EBADF;
        return -1;
    }
    if (rpce_handle_is_socket(handle)) {
        int sent = send((SOCKET)handle, (const char *)buffer, (int)count, 0);
        if (sent == SOCKET_ERROR) {
            errno = rpce_map_wsa_error(WSAGetLastError());
            return -1;
        }
        return (int64_t)sent;
    }
    DWORD written = 0;
    if (!WriteFile(handle, buffer, (DWORD)count, &written, NULL)) {
        errno = rpce_io_map_error(GetLastError());
        return -1;
    }
    return (int64_t)written;
}

int64_t rpce_read_fd(int fd, void *buffer, size_t count) {
    if (fd < 0) {
        errno = EBADF;
        return -1;
    }
    HANDLE handle = (HANDLE)_get_osfhandle(fd);
    if (handle == INVALID_HANDLE_VALUE) {
        errno = EBADF;
        return -1;
    }
    if (count == 0) {
        return 0;
    }
    if (rpce_handle_is_socket(handle)) {
        int received = recv((SOCKET)handle, (char *)buffer, (int)count, 0);
        if (received == SOCKET_ERROR) {
            errno = rpce_map_wsa_error(WSAGetLastError());
            return -1;
        }
        return (int64_t)received;
    }
    DWORD readCount = 0;
    if (!ReadFile(handle, buffer, (DWORD)count, &readCount, NULL)) {
        errno = rpce_io_map_error(GetLastError());
        return -1;
    }
    return (int64_t)readCount;
}

int rpce_fd_set_nonblocking(int fd, int enabled) {
    (void)enabled;
    /* No per-fd nonblocking flag exists for CRT descriptors; the matching
       rpce_read_fd_nb enforces would-block semantics via PeekNamedPipe. */
    if (_get_osfhandle(fd) == INVALID_HANDLE_VALUE) {
        errno = EBADF;
        return -1;
    }
    return 0;
}

int64_t rpce_read_fd_nb(int fd, void *buffer, size_t count) {
    if (fd < 0) {
        errno = EBADF;
        return -1;
    }
    HANDLE handle = (HANDLE)_get_osfhandle(fd);
    if (handle == INVALID_HANDLE_VALUE) {
        errno = EBADF;
        return -1;
    }
    if (count == 0) {
        return 0;
    }
    if (rpce_handle_is_socket(handle)) {
        /* Winsock has no MSG_DONTWAIT; toggle FIONBIO around the recv. The
           descriptor is single-owner (stream), so the brief nonblocking
           window is not observable by a concurrent reader. */
        unsigned long nonBlocking = 1;
        if (ioctlsocket((SOCKET)handle, FIONBIO, &nonBlocking) != 0) {
            errno = rpce_map_wsa_error(WSAGetLastError());
            return -1;
        }
        int received = recv((SOCKET)handle, (char *)buffer, (int)count, 0);
        int wsaError = received == SOCKET_ERROR ? WSAGetLastError() : 0;
        nonBlocking = 0;
        ioctlsocket((SOCKET)handle, FIONBIO, &nonBlocking);
        if (received == SOCKET_ERROR) {
            errno = rpce_map_wsa_error(wsaError);
            return -1;
        }
        return (int64_t)received;
    }
    DWORD available = 0;
    if (!PeekNamedPipe(handle, NULL, 0, NULL, &available, NULL)) {
        DWORD error = GetLastError();
        if (error == ERROR_BROKEN_PIPE) {
            return 0;
        }
        if (error != ERROR_INVALID_FUNCTION) {
            errno = rpce_io_map_error(error);
            return -1;
        }
        /* Not a pipe (regular file): a plain read cannot block on data. */
        return rpce_read_fd(fd, buffer, count);
    }
    if (available == 0) {
        errno = EAGAIN;
        return -1;
    }
    DWORD toRead = count > available ? available : (DWORD)count;
    DWORD readCount = 0;
    if (!ReadFile(handle, buffer, toRead, &readCount, NULL)) {
        errno = rpce_io_map_error(GetLastError());
        return -1;
    }
    return (int64_t)readCount;
}

/* Temporary diag-lane probe: env-gated append of raw poll error codes. */
static void rpce_diag_poll_log(const char *where, int fd, long code, long aux) {
    const char *enabled = getenv("RPCE_DIAG_PROBES");
    const char *path = getenv("RPCE_DIAG_LOG");
    if (!enabled || strcmp(enabled, "1") != 0 || !path) return;
    FILE *file = fopen(path, "a");
    if (!file) return;
    fprintf(file, "[diag-cpoll] %s fd=%d code=%ld aux=%ld\n", where, fd, code, aux);
    fclose(file);
}

int rpce_poll_fd(int fd, int events, int timeout_ms, int *out_revents) {
    if (!out_revents) {
        errno = EINVAL;
        return -1;
    }
    *out_revents = 0;
    if (fd < 0) {
        return 0;
    }
    HANDLE handle = (HANDLE)_get_osfhandle(fd);
    if (handle == INVALID_HANDLE_VALUE) {
        errno = EBADF;
        return -1;
    }
    if (rpce_handle_is_socket(handle)) {
        WSAPOLLFD pfd;
        pfd.fd = (SOCKET)handle;
        /* Translate POSIX/RPCE event bits to Winsock WSAPoll bits.
           POLLERR/POLLHUP are revents-only in Winsock; requesting them in
           events fails WSAPoll with WSAEINVAL, and they are always
           reported when they occur. */
        pfd.events = 0;
        if (events & RPCE_POLLIN) pfd.events |= POLLRDNORM | POLLIN;
        if (events & RPCE_POLLOUT) pfd.events |= POLLOUT;
        pfd.revents = 0;
        int rc = WSAPoll(&pfd, 1, timeout_ms);
        if (rc == SOCKET_ERROR) {
            int wsaError = WSAGetLastError();
            rpce_diag_poll_log("wsapoll-error", fd, wsaError, pfd.events);
            errno = rpce_map_wsa_error(wsaError);
            return -1;
        }
        if (rc == 0) {
            return 0;
        }
        /* Translate Winsock revents back to RPCE bits. */
        int translated = 0;
        if (pfd.revents & (POLLRDNORM | POLLIN)) translated |= RPCE_POLLIN;
        if (pfd.revents & POLLOUT) translated |= RPCE_POLLOUT;
        if (pfd.revents & POLLERR) translated |= RPCE_POLLERR;
        if (pfd.revents & POLLHUP) translated |= RPCE_POLLHUP;
        if (pfd.revents & POLLNVAL) translated |= RPCE_POLLNVAL;
        *out_revents = translated;
        return 1;
    }
    if (!(events & RPCE_POLLIN)) {
        /* Write-readiness cannot be probed on pipe handles; report ready
           and let the blocking write apply flow control. */
        *out_revents = (events & RPCE_POLLOUT) ? RPCE_POLLOUT : 0;
        return *out_revents ? 1 : 0;
    }
    ULONGLONG deadline = GetTickCount64() + (timeout_ms > 0 ? (ULONGLONG)timeout_ms : 0);
    for (;;) {
        int revents = 0;
        DWORD available = 0;
        if (PeekNamedPipe(handle, NULL, 0, NULL, &available, NULL)) {
            if (available > 0) {
                revents |= RPCE_POLLIN;
            }
        } else {
            DWORD error = GetLastError();
            if (error == ERROR_BROKEN_PIPE) {
                revents |= RPCE_POLLHUP;
            } else if (error != ERROR_INVALID_FUNCTION) {
                rpce_diag_poll_log("peek-error", fd, (long)error, 0);
                errno = rpce_io_map_error(error);
                return -1;
            } else {
                /* Not a pipe (regular file): reads cannot block on data. */
                revents |= RPCE_POLLIN;
            }
        }
        if (revents != 0) {
            *out_revents = revents;
            return 1;
        }
        if (timeout_ms == 0) {
            return 0;
        }
        ULONGLONG now = GetTickCount64();
        if (now >= deadline) {
            return 0;
        }
        ULONGLONG remaining = deadline - now;
        Sleep(remaining > 5 ? 5 : (DWORD)remaining);
    }
}

int rpce_socketpair(int domain, int type, int protocol, int fds[2]) {
    (void)protocol;
    if (!fds || domain != AF_UNIX || (type & 0xF) != SOCK_STREAM) {
        errno = EINVAL;
        return -1;
    }
    WSADATA wsa;
    if (WSAStartup(MAKEWORD(2, 2), &wsa) != 0) {
        errno = ENOTSUP;
        return -1;
    }
    SOCKET listener = WSASocketW(AF_UNIX, SOCK_STREAM, 0, NULL, 0, 0);
    if (listener == INVALID_SOCKET) {
        errno = rpce_io_map_error((DWORD)WSAGetLastError());
        return -1;
    }
    static volatile LONG rpce_pair_counter = 0;
    LONG serial = InterlockedIncrement(&rpce_pair_counter);
    char path_utf8[512];
    DWORD temp_len = GetTempPathA(sizeof(path_utf8), path_utf8);
    if (temp_len == 0 || temp_len >= sizeof(path_utf8) - 64) {
        closesocket(listener);
        errno = ENAMETOOLONG;
        return -1;
    }
    snprintf(path_utf8 + temp_len, sizeof(path_utf8) - temp_len, "rpce-pair-%lu-%ld.sock",
             (unsigned long)GetCurrentProcessId(), (long)serial);
    struct sockaddr_un address;
    memset(&address, 0, sizeof(address));
    address.sun_family = AF_UNIX;
    strncpy(address.sun_path, path_utf8, sizeof(address.sun_path) - 1);
    int ok = 0;
    SOCKET client = INVALID_SOCKET;
    SOCKET server = INVALID_SOCKET;
    if (bind(listener, (struct sockaddr *)&address, (int)sizeof(address)) == 0 && listen(listener, 1) == 0) {
        client = WSASocketW(AF_UNIX, SOCK_STREAM, 0, NULL, 0, 0);
        if (client != INVALID_SOCKET &&
            connect(client, (struct sockaddr *)&address, (int)sizeof(address)) == 0) {
            server = accept(listener, NULL, NULL);
            ok = server != INVALID_SOCKET;
        }
    }
    if (listener != INVALID_SOCKET) {
        closesocket(listener);
    }
    DeleteFileA(path_utf8);
    if (!ok) {
        if (client != INVALID_SOCKET) {
            closesocket(client);
        }
        if (server != INVALID_SOCKET) {
            closesocket(server);
        }
        errno = rpce_io_map_error((DWORD)WSAGetLastError());
        return -1;
    }
    int server_fd = _open_osfhandle((intptr_t)server, _O_RDWR);
    int client_fd = _open_osfhandle((intptr_t)client, _O_RDWR);
    if (server_fd < 0 || client_fd < 0) {
        if (server_fd >= 0) {
            _close(server_fd);
        } else {
            closesocket(server);
        }
        if (client_fd >= 0) {
            _close(client_fd);
        } else {
            closesocket(client);
        }
        errno = EBADF;
        return -1;
    }
    fds[0] = server_fd;
    fds[1] = client_fd;
    return 0;
}

int rpce_close_fd(int fd) {
    if (_close(fd) == 0) return 0;
    errno = EBADF;
    return -1;
}

int rpce_unlink_path(const char *path) {
    return rpce_unlink_at(-1, path, 0);
}

int rpce_rename_path(const char *from_path, const char *to_path) {
    return rpce_rename_at(-1, from_path, -1, to_path);
}

void rpce_sync_all(void) {
    /* Per-fd fsync covers durability at the write sites; no global flush. */
}

int64_t rpce_lseek_fd(int fd, int64_t offset, int whence) {
    return (int64_t)_lseeki64(fd, offset, whence);
}

#else /* POSIX: macOS & Linux */

#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <sys/socket.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <unistd.h>

#if defined(__APPLE__)
#include <sys/clonefile.h>
#include <sys/mount.h>
#elif defined(__linux__)
#include <linux/fs.h>
#include <linux/magic.h>
#include <sys/ioctl.h>
#include <sys/vfs.h>
#endif

int rpce_directory_search_flags(void) {
#if defined(__APPLE__)
    return O_SEARCH;
#elif defined(__linux__)
    return O_PATH | O_DIRECTORY;
#else
    return O_RDONLY | O_DIRECTORY;
#endif
}

int rpce_rename_exclusive(int from_dir_fd, const char *from_name, int to_dir_fd, const char *to_name) {
#if defined(__APPLE__)
    return renameatx_np(from_dir_fd, from_name, to_dir_fd, to_name, RENAME_EXCL);
#elif defined(__linux__)
    int rc = renameat2(from_dir_fd, from_name, to_dir_fd, to_name, RENAME_NOREPLACE);
    if (rc == 0 || (errno != EINVAL && errno != ENOSYS)) {
        return rc;
    }
    if (linkat(from_dir_fd, from_name, to_dir_fd, to_name, 0) != 0) {
        return -1;
    }
    if (unlinkat(from_dir_fd, from_name, 0) != 0) {
        int saved = errno;
        (void)unlinkat(to_dir_fd, to_name, 0);
        errno = saved;
        return -1;
    }
    return 0;
#else
    (void)from_dir_fd;
    (void)from_name;
    (void)to_dir_fd;
    (void)to_name;
    errno = ENOTSUP;
    return -1;
#endif
}

int rpce_rename_swap(int from_dir_fd, const char *from_name, int to_dir_fd, const char *to_name) {
#if defined(__APPLE__)
    return renameatx_np(from_dir_fd, from_name, to_dir_fd, to_name, RENAME_SWAP);
#elif defined(__linux__)
    return renameat2(from_dir_fd, from_name, to_dir_fd, to_name, RENAME_EXCHANGE);
#else
    (void)from_dir_fd;
    (void)from_name;
    (void)to_dir_fd;
    (void)to_name;
    errno = ENOTSUP;
    return -1;
#endif
}

int rpce_rename_atomic_path(const char *from_path, const char *to_path) {
    if (!from_path || !to_path) return EINVAL;
    return rename(from_path, to_path) == 0 ? 0 : errno;
}

int rpce_open_lock_file(const char *path, rpce_file_handle_t *out_handle) {
    if (!path || !out_handle) return EINVAL;
    int fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, (mode_t)0600);
    if (fd < 0) return errno;
    out_handle->raw = (intptr_t)fd;
    return 0;
}

int rpce_close_file_handle(rpce_file_handle_t handle) {
    int fd = (int)handle.raw;
    if (fd < 0) return EBADF;
    return close(fd) == 0 ? 0 : errno;
}

int rpce_file_lock(rpce_file_handle_t handle, bool exclusive, bool non_blocking) {
    int fd = (int)handle.raw;
    if (fd < 0) return EBADF;
    int op = (exclusive ? LOCK_EX : LOCK_SH) | (non_blocking ? LOCK_NB : 0);
    while (flock(fd, op) != 0) {
        if (errno == EINTR) continue;
        return errno;
    }
    return 0;
}

int rpce_file_lock_downgrade_to_shared(rpce_file_handle_t handle, bool non_blocking) {
    return rpce_file_lock(handle, false, non_blocking);
}

int rpce_file_unlock(rpce_file_handle_t handle) {
    int fd = (int)handle.raw;
    if (fd < 0) return EBADF;
    while (flock(fd, LOCK_UN) != 0) {
        if (errno == EINTR) continue;
        return errno;
    }
    return 0;
}

intptr_t rpce_write_no_sigpipe(int fd, const void *buffer, size_t count) {
#if defined(__linux__)
    sigset_t pipe_mask, prev_mask, pending_before;
    sigemptyset(&pipe_mask);
    sigaddset(&pipe_mask, SIGPIPE);
    sigemptyset(&pending_before);
    (void)sigpending(&pending_before);
    bool was_pending = sigismember(&pending_before, SIGPIPE) == 1;
    bool masked = pthread_sigmask(SIG_BLOCK, &pipe_mask, &prev_mask) == 0;

    ssize_t written = write(fd, buffer, count);
    int saved_errno = errno;

    if (masked) {
        if (written < 0 && saved_errno == EPIPE && !was_pending) {
            struct timespec zero_timeout = {0, 0};
            while (sigtimedwait(&pipe_mask, NULL, &zero_timeout) < 0 && errno == EINTR) {
            }
        }
        (void)pthread_sigmask(SIG_SETMASK, &prev_mask, NULL);
    }
    errno = saved_errno;
    return (intptr_t)written;
#else
    return (intptr_t)write(fd, buffer, count);
#endif
}

int rpce_try_lock_stderr(void) {
    return ftrylockfile(stderr);
}

void rpce_unlock_stderr(void) {
    funlockfile(stderr);
}

int rpce_filesystem_available_bytes(const char *path, uint64_t *out_bytes) {
    if (!path || !out_bytes) return EINVAL;
    struct statvfs vfs;
    if (statvfs(path, &vfs) != 0) return errno;
    uint64_t unit = vfs.f_frsize > 0 ? (uint64_t)vfs.f_frsize : (uint64_t)vfs.f_bsize;
    uint64_t blocks = (uint64_t)vfs.f_bavail;
    if (unit > 0 && blocks > UINT64_MAX / unit) {
        *out_bytes = UINT64_MAX;
    } else {
        *out_bytes = blocks * unit;
    }
    return 0;
}

int rpce_filesystem_reflink_candidate(const char *path) {
    if (!path) return -1;
#if defined(__APPLE__)
    struct statfs fs;
    if (statfs(path, &fs) != 0) return -1;
    return strcmp(fs.f_fstypename, "apfs") == 0 ? 1 : 0;
#elif defined(__linux__)
    struct statfs fs;
    if (statfs(path, &fs) != 0) return -1;
    return (fs.f_type == BTRFS_SUPER_MAGIC || fs.f_type == XFS_SUPER_MAGIC) ? 1 : 0;
#else
    (void)path;
    return 0;
#endif
}

int rpce_clone_file_path(const char *src_path, const char *dst_path) {
    if (!src_path || !dst_path) return EINVAL;
#if defined(__APPLE__)
    return clonefile(src_path, dst_path, 0) == 0 ? 0 : errno;
#elif defined(__linux__)
    int src_fd = open(src_path, O_RDONLY | O_CLOEXEC);
    if (src_fd < 0) return errno;
    struct stat st;
    if (fstat(src_fd, &st) != 0) {
        int saved = errno;
        close(src_fd);
        return saved;
    }
    int dst_fd = open(dst_path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, st.st_mode & 0777);
    if (dst_fd < 0) {
        int saved = errno;
        close(src_fd);
        return saved;
    }
    int rc = ioctl(dst_fd, FICLONE, src_fd);
    int saved = rc == 0 ? 0 : errno;
    close(dst_fd);
    close(src_fd);
    if (saved != 0) {
        (void)unlink(dst_path);
        if (saved == EOPNOTSUPP || saved == ENOTTY || saved == EINVAL || saved == EXDEV) {
            return ENOTSUP;
        }
    }
    return saved;
#else
    return ENOTSUP;
#endif
}

int rpce_clone_file_fd_at(int src_fd, int dst_dir_fd, const char *dst_name, uint32_t flags) {
    if (src_fd < 0 || dst_dir_fd < 0 || !dst_name) return EINVAL;
#if defined(__APPLE__)
    return fclonefileat(src_fd, dst_dir_fd, dst_name, flags) == 0 ? 0 : errno;
#elif defined(__linux__)
    (void)flags;
    struct stat st;
    if (fstat(src_fd, &st) != 0) return errno;
    int dst_fd = openat(dst_dir_fd, dst_name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, st.st_mode & 0777);
    if (dst_fd < 0) return errno;
    int rc = ioctl(dst_fd, FICLONE, src_fd);
    int saved = rc == 0 ? 0 : errno;
    close(dst_fd);
    if (saved != 0) {
        (void)unlinkat(dst_dir_fd, dst_name, 0);
        if (saved == EOPNOTSUPP || saved == ENOTTY || saved == EINVAL || saved == EXDEV) {
            return ENOTSUP;
        }
    }
    return saved;
#else
    (void)flags;
    return ENOTSUP;
#endif
}

/* ---- POSIX-flavored fd-relative operations (thin wrappers) ---- */

#include <dirent.h>
#include <fcntl.h>
#include <stdlib.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

static void rpce_fill_stat_posix(const struct stat *st, rpce_stat_t *out) {
    memset(out, 0, sizeof(*out));
    out->st_mode = (uint32_t)st->st_mode;
    out->st_uid = (uint32_t)st->st_uid;
    out->st_gid = (uint32_t)st->st_gid;
    out->st_size = (int64_t)st->st_size;
#if defined(__APPLE__)
    out->st_mtim.tv_sec = (int64_t)st->st_mtimespec.tv_sec;
    out->st_mtim.tv_nsec = (int64_t)st->st_mtimespec.tv_nsec;
    out->st_ctim.tv_sec = (int64_t)st->st_ctimespec.tv_sec;
    out->st_ctim.tv_nsec = (int64_t)st->st_ctimespec.tv_nsec;
#else
    out->st_mtim.tv_sec = (int64_t)st->st_mtim.tv_sec;
    out->st_mtim.tv_nsec = (int64_t)st->st_mtim.tv_nsec;
    out->st_ctim.tv_sec = (int64_t)st->st_ctim.tv_sec;
    out->st_ctim.tv_nsec = (int64_t)st->st_ctim.tv_nsec;
#endif
    out->st_ino = (uint64_t)st->st_ino;
    out->st_dev = (uint64_t)st->st_dev;
    out->st_nlink = (uint32_t)st->st_nlink;
#if defined(__APPLE__)
    out->st_gen = (uint32_t)st->st_gen;
    out->st_flags = (uint32_t)st->st_flags;
#else
    out->st_gen = 0;
    out->st_flags = 0;
#endif
}

int rpce_stat_path(const char *path, rpce_stat_t *out) {
    struct stat st;
    if (!path || !out) {
        errno = EINVAL;
        return -1;
    }
    if (stat(path, &st) != 0) return -1;
    rpce_fill_stat_posix(&st, out);
    return 0;
}

int rpce_lstat_path(const char *path, rpce_stat_t *out) {
    struct stat st;
    if (!path || !out) {
        errno = EINVAL;
        return -1;
    }
    if (lstat(path, &st) != 0) return -1;
    rpce_fill_stat_posix(&st, out);
    return 0;
}

int rpce_fstat_fd(int fd, rpce_stat_t *out) {
    struct stat st;
    if (!out) {
        errno = EINVAL;
        return -1;
    }
    if (fstat(fd, &st) != 0) return -1;
    rpce_fill_stat_posix(&st, out);
    return 0;
}

int rpce_fstatat_fd(int dirfd, const char *path, int follow_symlinks, rpce_stat_t *out) {
    struct stat st;
    if (!path || !out) {
        errno = EINVAL;
        return -1;
    }
    int flags = follow_symlinks ? 0 : AT_SYMLINK_NOFOLLOW;
    if (fstatat(dirfd < 0 ? AT_FDCWD : dirfd, path, &st, flags) != 0) return -1;
    rpce_fill_stat_posix(&st, out);
    return 0;
}

int rpce_open_at(int dirfd, const char *path, int oflags, uint32_t mode) {
    if (!path) {
        errno = EINVAL;
        return -1;
    }
    if (dirfd < 0) return open(path, oflags, (mode_t)mode);
    return openat(dirfd, path, oflags, (mode_t)mode);
}

int rpce_unlink_at(int dirfd, const char *path, int flags) {
    if (!path) {
        errno = EINVAL;
        return -1;
    }
    return unlinkat(dirfd < 0 ? AT_FDCWD : dirfd, path, flags);
}

int rpce_mkdir_at(int dirfd, const char *path, uint32_t mode) {
    if (!path) {
        errno = EINVAL;
        return -1;
    }
    if (dirfd < 0) return mkdir(path, (mode_t)mode);
    return mkdirat(dirfd, path, (mode_t)mode);
}

int rpce_rename_at(int from_dirfd, const char *from_name, int to_dirfd, const char *to_name) {
    if (!from_name || !to_name) {
        errno = EINVAL;
        return -1;
    }
    return renameat(from_dirfd < 0 ? AT_FDCWD : from_dirfd, from_name,
                    to_dirfd < 0 ? AT_FDCWD : to_dirfd, to_name);
}

int rpce_flock_fd(int fd, int operation) {
    return flock(fd, operation);
}

int rpce_fsync_fd(int fd) {
    return fsync(fd);
}

int rpce_fd_path(int fd, char *buffer, size_t buffer_size) {
    if (!buffer || buffer_size == 0) {
        errno = EINVAL;
        return -1;
    }
#if defined(__APPLE__)
    if (fcntl(fd, F_GETPATH, buffer) == 0) return (int)strlen(buffer);
#elif defined(__linux__)
    char proc_path[64];
    snprintf(proc_path, sizeof(proc_path), "/proc/self/fd/%d", fd);
    ssize_t length = readlink(proc_path, buffer, buffer_size - 1);
    if (length > 0) {
        buffer[length] = '\0';
        return (int)length;
    }
#else
    errno = ENOTSUP;
#endif
    return -1;
}

int rpce_fchmod_fd(int fd, uint32_t mode) {
    return fchmod(fd, (mode_t)mode);
}

int rpce_ftruncate_fd(int fd, int64_t length) {
    return ftruncate(fd, (off_t)length);
}

int64_t rpce_pread_fd(int fd, void *buffer, size_t count, int64_t offset) {
    return (int64_t)pread(fd, buffer, count, (off_t)offset);
}

int64_t rpce_pwrite_fd(int fd, const void *buffer, size_t count, int64_t offset) {
    return (int64_t)pwrite(fd, buffer, count, (off_t)offset);
}

int rpce_dup_cloexec(int fd) {
    return fcntl(fd, F_DUPFD_CLOEXEC, 0);
}

char **rpce_list_dir_names(int dirfd, size_t *out_count) {
    if (!out_count || dirfd < 0) {
        errno = EINVAL;
        return NULL;
    }
    *out_count = 0;
    int dup_fd = fcntl(dirfd, F_DUPFD_CLOEXEC, 0);
    if (dup_fd < 0) return NULL;
    /* The dup shares the directory offset with dirfd; rewind so repeat
       scans see the full listing instead of EOF. */
    (void)lseek(dup_fd, 0, SEEK_SET);
    DIR *dir = fdopendir(dup_fd);
    if (!dir) {
        close(dup_fd);
        return NULL;
    }
    char **names = NULL;
    size_t count = 0;
    size_t capacity = 0;
    struct dirent *entry;
    int failed = 0;
    errno = 0;
    while ((entry = readdir(dir)) != NULL) {
        if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) continue;
        if (count == capacity) {
            size_t grown = capacity ? capacity * 2 : 16;
            char **grown_list = (char **)realloc(names, grown * sizeof(char *));
            if (!grown_list) {
                failed = 1;
                break;
            }
            names = grown_list;
            capacity = grown;
        }
        names[count] = strdup(entry->d_name);
        if (!names[count]) {
            failed = 1;
            break;
        }
        count++;
    }
    int saved_errno = errno;
    closedir(dir);
    if (failed || saved_errno != 0) {
        rpce_free_string_list(names, count);
        errno = failed ? ENOMEM : saved_errno;
        return NULL;
    }
    if (!names) {
        names = (char **)malloc(sizeof(char *));
        if (!names) {
            errno = ENOMEM;
            return NULL;
        }
    }
    *out_count = count;
    return names;
}

void rpce_free_string_list(char **list, size_t count) {
    if (!list) return;
    for (size_t i = 0; i < count; i++) {
        free(list[i]);
    }
    free(list);
}

int rpce_access_path(const char *path, int mode) {
    if (!path) {
        errno = EINVAL;
        return -1;
    }
    return access(path, mode);
}

int64_t rpce_readlink_path(const char *path, char *buffer, size_t capacity) {
    if (!path || !buffer || capacity == 0) {
        errno = EINVAL;
        return -1;
    }
    return (int64_t)readlink(path, buffer, capacity);
}

uint32_t rpce_current_uid(void) {
    return (uint32_t)getuid();
}

int64_t rpce_write_fd(int fd, const void *buffer, size_t count) {
    return (int64_t)write(fd, buffer, count);
}

int64_t rpce_read_fd(int fd, void *buffer, size_t count) {
    return (int64_t)read(fd, buffer, count);
}

int rpce_fd_set_nonblocking(int fd, int enabled) {
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags < 0) return -1;
    flags = enabled ? (flags | O_NONBLOCK) : (flags & ~O_NONBLOCK);
    return fcntl(fd, F_SETFL, flags);
}

int64_t rpce_read_fd_nb(int fd, void *buffer, size_t count) {
    return (int64_t)read(fd, buffer, count);
}

int rpce_poll_fd(int fd, int events, int timeout_ms, int *out_revents) {
    if (!out_revents) {
        errno = EINVAL;
        return -1;
    }
    struct pollfd pfd;
    pfd.fd = fd;
    pfd.events = (short)events;
    pfd.revents = 0;
    int rc;
    do {
        rc = poll(&pfd, 1, timeout_ms);
    } while (rc < 0 && errno == EINTR);
    if (rc < 0) {
        return -1;
    }
    *out_revents = pfd.revents;
    return rc;
}

int rpce_socketpair(int domain, int type, int protocol, int fds[2]) {
    return socketpair(domain, type, protocol, fds);
}

int rpce_close_fd(int fd) {
    return close(fd);
}

int rpce_unlink_path(const char *path) {
    if (!path) {
        errno = EINVAL;
        return -1;
    }
    return unlink(path);
}

int rpce_rename_path(const char *from_path, const char *to_path) {
    if (!from_path || !to_path) {
        errno = EINVAL;
        return -1;
    }
    return rename(from_path, to_path);
}

void rpce_sync_all(void) {
    sync();
}

int64_t rpce_lseek_fd(int fd, int64_t offset, int whence) {
    return (int64_t)lseek(fd, (off_t)offset, whence);
}
#endif
