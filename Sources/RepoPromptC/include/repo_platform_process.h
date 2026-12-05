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

// Resolve the executable path of a running process by PID into UTF-8 out_path.
// Returns 0 on success, or an OS/POSIX error code on failure.
int rpce_process_executable_path(int64_t pid, char *out_path, size_t capacity);

#ifdef __cplusplus
}
#endif

#endif /* REPOPROMPT_PLATFORM_PROCESS_H */
