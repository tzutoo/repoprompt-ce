#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE
#endif

#include "repo_platform_io.h"

#include <errno.h>
#include <stdio.h>
#include <string.h>

#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <io.h>
#include <stdlib.h>

static int rpce_io_utf8_to_wide(const char *utf8, wchar_t *out, int out_cap) {
    if (!utf8 || !out || out_cap <= 0) return 0;
    return MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8, -1, out, out_cap);
}

int rpce_directory_search_flags(void) {
    return 0;
}

int rpce_rename_exclusive(int from_dir_fd, const char *from_name, int to_dir_fd, const char *to_name) {
    (void)from_dir_fd;
    (void)to_dir_fd;
    if (!from_name || !to_name) {
        errno = EINVAL;
        return -1;
    }
    wchar_t wfrom[4096], wto[4096];
    if (rpce_io_utf8_to_wide(from_name, wfrom, 4096) <= 0 ||
        rpce_io_utf8_to_wide(to_name, wto, 4096) <= 0) {
        errno = EINVAL;
        return -1;
    }
    if (!MoveFileExW(wfrom, wto, MOVEFILE_WRITE_THROUGH)) {
        DWORD err = GetLastError();
        errno = (err == ERROR_ALREADY_EXISTS || err == ERROR_FILE_EXISTS) ? EEXIST : EIO;
        return -1;
    }
    return 0;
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

#else /* POSIX: macOS & Linux */

#include <fcntl.h>
#include <limits.h>
#include <signal.h>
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
#endif
