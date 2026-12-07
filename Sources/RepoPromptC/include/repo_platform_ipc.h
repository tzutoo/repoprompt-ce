#ifndef REPOPROMPT_PLATFORM_IPC_H
#define REPOPROMPT_PLATFORM_IPC_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct rpce_ipc_handle {
    intptr_t raw;
} rpce_ipc_handle_t;

typedef struct rpce_ipc_peer_info {
    int32_t pid;
    uint32_t uid;
    bool has_pid;
    bool has_uid;
    char user_sid[128];
} rpce_ipc_peer_info_t;

// Create a listening local IPC server endpoint.
// - POSIX: AF_UNIX SOCK_STREAM at `endpoint` (0600 permissions, FD_CLOEXEC, SO_NOSIGPIPE on macOS).
//   Fails with EADDRINUSE if another live daemon is already accepting on `endpoint`; removes a stale socket.
// - Windows: Named Pipe server (`\\.\pipe\<name>`) with owner-only DACL and FILE_FLAG_FIRST_PIPE_INSTANCE.
// Returns 0 on success, or an OS/POSIX error code on failure.
int rpce_ipc_listen(const char *endpoint, int backlog, rpce_ipc_handle_t *out_server);

// Accept one client connection from a listening server handle.
// - POSIX: blocks in poll/accept until a client connects or `stop_fd` becomes readable.
// - Windows: runs overlapped ConnectNamedPipe on the current instance (cancellable via `stop_handle`),
//   immediately opens the next listening instance so concurrent clients never hit ERROR_PIPE_BUSY,
//   and validates client user SID matches the current user.
// Returns 0 on accepted client (*out_client and *out_peer populated),
// 1 if stopped/cancelled, or a positive OS/POSIX error code on error.
int rpce_ipc_accept(
    rpce_ipc_handle_t *server_inout,
    const char *endpoint,
    rpce_ipc_handle_t stop_signal,
    rpce_ipc_handle_t *out_client,
    rpce_ipc_peer_info_t *out_peer
);

// Connect a client to a local IPC server endpoint.
// Returns 0 on success (*out_client populated), or positive OS/POSIX error code on failure.
int rpce_ipc_connect(const char *endpoint, uint32_t timeout_ms, rpce_ipc_handle_t *out_client);

// Read up to `max_bytes` from an IPC stream. Returns bytes read (>0), 0 on EOF, or -1 on error (*out_err set).
intptr_t rpce_ipc_read(rpce_ipc_handle_t client, void *buffer, size_t max_bytes, int *out_err);

// Write all `length` bytes to an IPC stream without raising SIGPIPE. Returns 0 on success, or error code.
int rpce_ipc_write_all(rpce_ipc_handle_t client, const void *buffer, size_t length);

// Unblock active read/write syscalls on an IPC stream without releasing the OS descriptor.
// - POSIX: shutdown(fd, SHUT_RDWR)
// - Windows: CancelIoEx(h, NULL)
void rpce_ipc_shutdown(rpce_ipc_handle_t handle);

// Shutdown and close an IPC stream or server handle.
void rpce_ipc_close(rpce_ipc_handle_t handle);

// Create a stop-signal pair for cancelling rpce_ipc_accept cleanly.
// POSIX: self-pipe [read_fd, write_fd]; Windows: manual-reset unnamed Event (read == write handle).
int rpce_ipc_stop_signal_create(rpce_ipc_handle_t *out_wait_handle, rpce_ipc_handle_t *out_trigger_handle);
void rpce_ipc_stop_signal_trigger(rpce_ipc_handle_t trigger_handle);
void rpce_ipc_stop_signal_close(rpce_ipc_handle_t wait_handle, rpce_ipc_handle_t trigger_handle);

// Out-of-band kill signal watcher & sender:
// - macOS/Linux: creates/watches a private kill-signal file path (`O_EVTONLY` / `inotify` / stat fallback).
// - Windows: creates/signals a manual-reset named Event (`Local\RepoPromptCE-Kill-<token>`) with owner DACL.
int rpce_kill_signal_trigger_path(const char *path_or_event_name);
int rpce_kill_signal_wait(const char *path_or_event_name, rpce_ipc_handle_t stop_wait_handle, uint32_t poll_ms);

// Graceful daemon shutdown signal registration (SIGTERM/SIGINT on POSIX, SetConsoleCtrlHandler on Windows).
void rpce_daemon_shutdown_signal_install(void);
bool rpce_daemon_shutdown_signal_requested(void);
void rpce_daemon_shutdown_signal_reset(void);
void rpce_daemon_shutdown_signal_restore(void);

#ifdef __cplusplus
}
#endif

#endif /* REPOPROMPT_PLATFORM_IPC_H */
