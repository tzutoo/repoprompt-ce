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

// Directory search open flags (O_SEARCH on Darwin, O_PATH|O_DIRECTORY on Linux, RPCE_O_DIRECTORY bit on Windows).
int rpce_directory_search_flags(void);

// Writes the filesystem path of an open fd into buffer (NUL-terminated).
// Returns the byte length excluding the terminator, or -1 with errno set.
int rpce_fd_path(int fd, char *buffer, size_t buffer_size);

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

// POSIX-style stat snapshot for the domain runtime's mutation fences.
// Field names mirror POSIX stat members so call sites read identically on
// every platform. Windows synthesizes mode from file attributes (regular
// files report 0600, directories 0700, symlinks 0777) and uid/gid as 0
// (self); inode/device come from the volume serial and file index.
typedef struct {
    uint32_t st_mode;
    uint32_t st_uid;
    uint32_t st_gid;
    int64_t st_size;
    struct {
        int64_t tv_sec;
        int64_t tv_nsec;
    } st_mtim;
    struct {
        int64_t tv_sec;
        int64_t tv_nsec;
    } st_ctim;
    uint64_t st_ino;
    uint64_t st_dev;
    uint32_t st_nlink;
    uint32_t st_gen;
    /* BSD file flags (Darwin st_flags); 0 on every other platform. */
    uint32_t st_flags;
} rpce_stat_t;

int rpce_stat_path(const char *path, rpce_stat_t *out);
int rpce_lstat_path(const char *path, rpce_stat_t *out);
int rpce_fstat_fd(int fd, rpce_stat_t *out);
int rpce_fstatat_fd(int dirfd, const char *path, int follow_symlinks, rpce_stat_t *out);

// Open relative to a directory fd (dirfd < 0 means the plain path). oflags
// carries system O_* bits on POSIX; on Windows the standard access/create
// bits come from <fcntl.h> and the RPCE_O_* bits (0150000000 octal range:
// NOFOLLOW/DIRECTORY/CLOEXEC/NONBLOCK) are defined by the Swift shim.
// Returns a CRT fd on Windows, a plain fd on POSIX; -1 with errno on failure.
int rpce_open_at(int dirfd, const char *path, int oflags, uint32_t mode);
int rpce_unlink_at(int dirfd, const char *path, int flags);
int rpce_mkdir_at(int dirfd, const char *path, uint32_t mode);
int rpce_rename_at(int from_dirfd, const char *from_name, int to_dirfd, const char *to_name);
int rpce_flock_fd(int fd, int operation);
int rpce_fsync_fd(int fd);
int rpce_fchmod_fd(int fd, uint32_t mode);
int rpce_ftruncate_fd(int fd, int64_t length);
int64_t rpce_pread_fd(int fd, void *buffer, size_t count, int64_t offset);
int64_t rpce_pwrite_fd(int fd, const void *buffer, size_t count, int64_t offset);
int rpce_dup_cloexec(int fd);
// Directory entry names (excluding "." and "..") as UTF-8 strings; caller
// frees with rpce_free_string_list. NULL on error with errno set.
char **rpce_list_dir_names(int dirfd, size_t *out_count);
void rpce_free_string_list(char **list, size_t count);
int rpce_access_path(const char *path, int mode);
int64_t rpce_readlink_path(const char *path, char *buffer, size_t capacity);
uint32_t rpce_current_uid(void);
int64_t rpce_write_fd(int fd, const void *buffer, size_t count);
int64_t rpce_read_fd(int fd, void *buffer, size_t count);
int rpce_fd_set_nonblocking(int fd, int enabled);
int64_t rpce_read_fd_nb(int fd, void *buffer, size_t count);
#define RPCE_POLLIN 0x0001
#define RPCE_POLLOUT 0x0004
#define RPCE_POLLERR 0x0008
#define RPCE_POLLHUP 0x0010
#define RPCE_POLLNVAL 0x0020
// Single-fd poll(2). Returns 1 with *out_revents (RPCE_POLL* bits) when an
// event fires, 0 on timeout, -1 on error (errno set). On Windows, write
// readiness cannot be probed for pipes: POLLOUT-only waits return ready
// immediately and the blocking write enforces flow control.
int rpce_poll_fd(int fd, int events, int timeout_ms, int *out_revents);
// AF_UNIX stream socketpair(2) returning CRT descriptors. Windows has no
// socketpair(); implemented via a temporary AF_UNIX listener.
int rpce_socketpair(int domain, int type, int protocol, int fds[2]);
int rpce_close_fd(int fd);
int rpce_unlink_path(const char *path);
int rpce_rename_path(const char *from_path, const char *to_path);
void rpce_sync_all(void);
int64_t rpce_lseek_fd(int fd, int64_t offset, int whence);

#ifdef __cplusplus
}
#endif

#endif /* REPOPROMPT_PLATFORM_IO_H */
