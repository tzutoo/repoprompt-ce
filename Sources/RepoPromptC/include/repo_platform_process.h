#ifndef REPOPROMPT_PLATFORM_PROCESS_H
#define REPOPROMPT_PLATFORM_PROCESS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct rpce_peer_credentials {
    int64_t pid;      /* -1 if unavailable */
    uint32_t uid;     /* POSIX uid; 0 on Windows */
    bool has_pid;
    bool has_uid;
} rpce_peer_credentials_t;

// Switch stdin/stdout to binary mode on Windows (_O_BINARY); no-op on POSIX.
int rpce_set_stdio_binary_mode(void);

// Query peer PID/UID on a local connected socket (macOS LOCAL_PEERPID+getpeereid; Linux SO_PEERCRED).
// Returns 0 on success, or error code on failure.
int rpce_socket_peer_credentials(int socket_fd, rpce_peer_credentials_t *out_creds);

// Accept a socket connection with FD_CLOEXEC set atomically where supported.
int rpce_accept_cloexec(int listen_fd);

// Query physical RAM and current open file-descriptor/handle count.
int rpce_host_memory_bytes(uint64_t *out_total_bytes, uint64_t *out_available_bytes);
int rpce_host_open_handle_count(uint32_t *out_count);

// Non-destructive child exit probe via POSIX waitid(P_PID, pid, ..., WEXITED | WNOHANG | WNOWAIT).
// Returns:
//   1  if the child has terminated (exited, killed, or dumped) and is ready to reap
//   0  if the child is still running
//  -1  on error (sets *out_errno to errno; e.g. ECHILD if already reaped or not a child)
int rpce_waitid_probe_exited(int64_t pid, int *out_errno);

// Liveness probe for any process (not just launcher children), equivalent
// to kill(pid, 0). Returns 1 if the process exists, 0 if it does not, and
// -1 on error with errno set (e.g. EACCES when existence is confirmed but
// the probe is denied).
int rpce_process_alive(int64_t pid);

// Resolve the executable path of a running process by PID into UTF-8 out_path.
// Returns 0 on success, or an OS/POSIX error code on failure.
int rpce_process_executable_path(int64_t pid, char *out_path, size_t capacity);

// Parent process ID of the current process, or -1 when unavailable.
int64_t rpce_parent_process_id(void);

// Windows process primitives backing the Swift process layer's os(Windows)
// branches. POSIX builds stub these with ENOTSUP. Handle ownership for
// spawned children lives in a C-side pid->HANDLE registry: wait consumes
// (and closes) the handle, terminate/probe do not.
int rpce_windows_spawn(const char *command, char *const *arguments, char *const *env_pairs,
                       const char *cwd, int merge_stderr,
                       int32_t *out_pid, int *out_stdin_fd, int *out_stdout_fd, int *out_stderr_fd);
// Returns 1 when the child exited (exit code consumed), 0 while still
// running, -1 on error (errno set; ESRCH when the PID is unknown).
int rpce_windows_process_wait(int64_t pid, int32_t timeout_ms, int32_t *out_exit_code);
// Returns 0 when termination was requested, -1 on error (errno set).
int rpce_windows_process_terminate(int64_t pid);
// Non-consuming exit probe: 1 exited, 0 running, -1 error (errno set;
// ECHILD when the PID is unknown, mirroring waitid ownership loss).
int rpce_windows_process_probe_exited(int64_t pid);

#ifdef __cplusplus
}
#endif

#endif /* REPOPROMPT_PLATFORM_PROCESS_H */
