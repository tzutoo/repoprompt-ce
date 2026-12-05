#ifndef REPOPROMPT_PLATFORM_IO_H
#define REPOPROMPT_PLATFORM_IO_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Opaque native file handle: POSIX file descriptor (int) on macOS/Linux, Win32 HANDLE on Windows.
typedef struct rpce_file_handle {
    intptr_t raw;
} rpce_file_handle_t;

// Directory search open flags (O_SEARCH on Darwin, O_PATH|O_DIRECTORY on Linux, 0 on Windows).
int rpce_directory_search_flags(void);

// Exclusive rename (fails with EEXIST if destination exists). Returns 0 on success, -1 with errno set on failure.
int rpce_rename_exclusive(int from_dir_fd, const char *from_name, int to_dir_fd, const char *to_name);

// Atomic directory-entry swap (macOS RENAME_SWAP / Linux RENAME_EXCHANGE). Returns 0 on success, -1 with errno set.
int rpce_rename_swap(int from_dir_fd, const char *from_name, int to_dir_fd, const char *to_name);

// Atomic replace rename by UTF-8 path (Windows uses FileRenameInfoEx POSIX_SEMANTICS + bounded retry).
// Returns 0 on success, or POSIX/OS error code on failure.
int rpce_rename_atomic_path(const char *from_path, const char *to_path);

// Open or create a private sidecar lock file handle (0600 on POSIX; SHARE_READ|WRITE|DELETE on Windows).
// Returns 0 on success with *out_handle populated, or an OS/POSIX error code on failure.
int rpce_open_lock_file(const char *path, rpce_file_handle_t *out_handle);

// Close a native file handle opened by rpce_open_lock_file.
int rpce_close_file_handle(rpce_file_handle_t handle);

// Advisory file lock on a native handle (supports exclusive & shared, blocking & non-blocking).
// Returns 0 on success, or POSIX error code (EWOULDBLOCK on contention).
int rpce_file_lock(rpce_file_handle_t handle, bool exclusive, bool non_blocking);

// Atomic exclusive-to-shared lock downgrade (POSIX flock(LOCK_SH); Windows two-byte-offset protocol).
int rpce_file_lock_downgrade_to_shared(rpce_file_handle_t handle, bool non_blocking);

// Unlock advisory file lock on a native handle.
int rpce_file_unlock(rpce_file_handle_t handle);

// Write to fd without raising SIGPIPE (Darwin relies on SO_NOSIGPIPE/F_SETNOSIGPIPE; Linux masks SIGPIPE).
intptr_t rpce_write_no_sigpipe(int fd, const void *buffer, size_t count);

// Non-blocking stderr stdio lock helpers.
int rpce_try_lock_stderr(void);
void rpce_unlock_stderr(void);

// Available filesystem bytes at UTF-8 path. Returns 0 on success, or error code on failure.
int rpce_filesystem_available_bytes(const char *path, uint64_t *out_bytes);

// Returns 1 if path resides on a reflink-capable filesystem (APFS, Btrfs, XFS, ReFS), 0 if not, -1 on error.
int rpce_filesystem_reflink_candidate(const char *path);

// Copy-on-write clone file at UTF-8 paths (fclonefileat / FICLONE / CopyFile2). Returns 0 on success or error code.
int rpce_clone_file_path(const char *src_path, const char *dst_path);

// Descriptor-relative copy-on-write clone (macOS fclonefileat / Linux FICLONE / Windows ENOTSUP).
// Returns 0 on success or POSIX errno on failure.
int rpce_clone_file_fd_at(int src_fd, int dst_dir_fd, const char *dst_name, uint32_t flags);

#ifdef __cplusplus
}
#endif

#endif /* REPOPROMPT_PLATFORM_IO_H */
