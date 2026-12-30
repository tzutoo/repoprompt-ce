#include "repo_platform_ipc.h"

#include <errno.h>
#include <stdatomic.h>
#include <string.h>

static atomic_bool g_rpce_daemon_shutdown_requested = false;

#if defined(_WIN32)

#define WIN32_LEAN_AND_MEAN
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#include <windows.h>
#include <sddl.h>
#include <stdio.h>
#include <stdlib.h>

static wchar_t *rpce_utf8_to_wide_ipc(const char *utf8) {
    if (!utf8) return NULL;
    int len = MultiByteToWideChar(CP_UTF8, 0, utf8, -1, NULL, 0);
    if (len <= 0) return NULL;
    wchar_t *wide = (wchar_t *)malloc((size_t)len * sizeof(wchar_t));
    if (!wide) return NULL;
    if (MultiByteToWideChar(CP_UTF8, 0, utf8, -1, wide, len) <= 0) {
        free(wide);
        return NULL;
    }
    return wide;
}

static bool rpce_get_current_user_sid_string(char *out_buf, size_t out_cap) {
    HANDLE token = NULL;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) {
        return false;
    }
    DWORD size = 0;
    GetTokenInformation(token, TokenUser, NULL, 0, &size);
    if (size == 0) {
        CloseHandle(token);
        return false;
    }
    TOKEN_USER *user = (TOKEN_USER *)malloc(size);
    if (!user) {
        CloseHandle(token);
        return false;
    }
    bool ok = false;
    if (GetTokenInformation(token, TokenUser, user, size, &size)) {
        LPSTR sid_str = NULL;
        if (ConvertSidToStringSidA(user->User.Sid, &sid_str) && sid_str) {
            strncpy(out_buf, sid_str, out_cap - 1);
            out_buf[out_cap - 1] = '\0';
            LocalFree(sid_str);
            ok = true;
        }
    }
    free(user);
    CloseHandle(token);
    return ok;
}

static bool rpce_build_owner_only_sd(PSECURITY_DESCRIPTOR *out_sd) {
    char sid[128];
    if (!rpce_get_current_user_sid_string(sid, sizeof(sid))) {
        return false;
    }
    char sddl[256];
    snprintf(sddl, sizeof(sddl), "D:(A;;GA;;;%s)", sid);
    return ConvertStringSecurityDescriptorToSecurityDescriptorA(
        sddl,
        SDDL_REVISION_1,
        out_sd,
        NULL
    ) != 0;
}

static int rpce_win_create_pipe_instance(const char *endpoint, bool first_instance, rpce_ipc_handle_t *out_server) {
    wchar_t *wide = rpce_utf8_to_wide_ipc(endpoint);
    if (!wide) return ENOMEM;

    PSECURITY_DESCRIPTOR sd = NULL;
    SECURITY_ATTRIBUTES sa;
    LPSECURITY_ATTRIBUTES psa = NULL;
    if (rpce_build_owner_only_sd(&sd)) {
        ZeroMemory(&sa, sizeof(sa));
        sa.nLength = sizeof(sa);
        sa.lpSecurityDescriptor = sd;
        sa.bInheritHandle = FALSE;
        psa = &sa;
    }

    DWORD open_mode = PIPE_ACCESS_DUPLEX | FILE_FLAG_OVERLAPPED;
    if (first_instance) {
        open_mode |= FILE_FLAG_FIRST_PIPE_INSTANCE;
    }
    HANDLE pipe = CreateNamedPipeW(
        wide,
        open_mode,
        PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS,
        PIPE_UNLIMITED_INSTANCES,
        65536,
        65536,
        0,
        psa
    );
    DWORD err = (pipe == INVALID_HANDLE_VALUE) ? GetLastError() : 0;
    if (sd) LocalFree(sd);
    free(wide);

    if (pipe == INVALID_HANDLE_VALUE) {
        if (err == ERROR_ACCESS_DENIED && first_instance) {
            return EADDRINUSE;
        }
        return (int)err;
    }
    out_server->raw = (intptr_t)pipe;
    return 0;
}

int rpce_ipc_listen(const char *endpoint, int backlog, rpce_ipc_handle_t *out_server) {
    (void)backlog;
    if (!endpoint || !out_server) return EINVAL;
    return rpce_win_create_pipe_instance(endpoint, true, out_server);
}

int rpce_ipc_accept(
    rpce_ipc_handle_t *server_inout,
    const char *endpoint,
    rpce_ipc_handle_t stop_signal,
    rpce_ipc_handle_t *out_client,
    rpce_ipc_peer_info_t *out_peer
) {
    if (!server_inout || !endpoint || !out_client) return EINVAL;
    HANDLE pipe = (HANDLE)server_inout->raw;
    if (pipe == INVALID_HANDLE_VALUE || pipe == NULL) return EINVAL;

    OVERLAPPED ov;
    ZeroMemory(&ov, sizeof(ov));
    ov.hEvent = CreateEventW(NULL, TRUE, FALSE, NULL);
    if (!ov.hEvent) return (int)GetLastError();

    BOOL connected = ConnectNamedPipe(pipe, &ov);
    DWORD err = connected ? ERROR_SUCCESS : GetLastError();
    if (!connected && err == ERROR_IO_PENDING) {
        HANDLE wait_handles[2] = { ov.hEvent, (HANDLE)stop_signal.raw };
        DWORD wait_count = (stop_signal.raw != 0 && stop_signal.raw != (intptr_t)INVALID_HANDLE_VALUE) ? 2 : 1;
        DWORD wait_rc = WaitForMultipleObjects(wait_count, wait_handles, FALSE, INFINITE);
        if (wait_rc == WAIT_OBJECT_0) {
            DWORD transferred = 0;
            if (!GetOverlappedResult(pipe, &ov, &transferred, FALSE)) {
                err = GetLastError();
            } else {
                err = ERROR_SUCCESS;
            }
        } else if (wait_rc == WAIT_OBJECT_0 + 1) {
            CancelIoEx(pipe, &ov);
            CloseHandle(ov.hEvent);
            return 1; // stopped
        } else {
            err = GetLastError();
        }
    }
    CloseHandle(ov.hEvent);

    if (err != ERROR_SUCCESS && err != ERROR_PIPE_CONNECTED) {
        return (int)err;
    }

    // Immediately replace the server handle with the next listening instance
    // (without FILE_FLAG_FIRST_PIPE_INSTANCE) so concurrent clients never hit ERROR_PIPE_BUSY.
    rpce_ipc_handle_t next_instance = { (intptr_t)INVALID_HANDLE_VALUE };
    (void)rpce_win_create_pipe_instance(endpoint, false, &next_instance);
    server_inout->raw = next_instance.raw;

    out_client->raw = (intptr_t)pipe;
    if (out_peer) {
        memset(out_peer, 0, sizeof(*out_peer));
        ULONG client_pid = 0;
        if (GetNamedPipeClientProcessId(pipe, &client_pid)) {
            out_peer->pid = (int32_t)client_pid;
            out_peer->has_pid = true;
        }
        if (ImpersonateNamedPipeClient(pipe)) {
            HANDLE thread_token = NULL;
            if (OpenThreadToken(GetCurrentThread(), TOKEN_QUERY, TRUE, &thread_token)) {
                DWORD size = 0;
                GetTokenInformation(thread_token, TokenUser, NULL, 0, &size);
                TOKEN_USER *user = size > 0 ? (TOKEN_USER *)malloc(size) : NULL;
                if (user && GetTokenInformation(thread_token, TokenUser, user, size, &size)) {
                    LPSTR sid_str = NULL;
                    if (ConvertSidToStringSidA(user->User.Sid, &sid_str) && sid_str) {
                        strncpy(out_peer->user_sid, sid_str, sizeof(out_peer->user_sid) - 1);
                        LocalFree(sid_str);
                    }
                }
                free(user);
                CloseHandle(thread_token);
            }
            RevertToSelf();
        }
    }
    return 0;
}

int rpce_ipc_connect(const char *endpoint, uint32_t timeout_ms, rpce_ipc_handle_t *out_client) {
    if (!endpoint || !out_client) return EINVAL;
    wchar_t *wide = rpce_utf8_to_wide_ipc(endpoint);
    if (!wide) return ENOMEM;

    DWORD wait_ms = timeout_ms > 0 ? (DWORD)timeout_ms : 2000;
    for (int attempt = 0; attempt < 5; attempt++) {
        HANDLE h = CreateFileW(
            wide,
            GENERIC_READ | GENERIC_WRITE,
            0,
            NULL,
            OPEN_EXISTING,
            FILE_FLAG_OVERLAPPED,
            NULL
        );
        if (h != INVALID_HANDLE_VALUE) {
            free(wide);
            out_client->raw = (intptr_t)h;
            return 0;
        }
        DWORD err = GetLastError();
        if (err != ERROR_PIPE_BUSY) {
            free(wide);
            return (int)err;
        }
        if (!WaitNamedPipeW(wide, wait_ms)) {
            DWORD wait_err = GetLastError();
            free(wide);
            return (int)wait_err;
        }
    }
    free(wide);
    return ETIMEDOUT;
}

intptr_t rpce_ipc_read(rpce_ipc_handle_t client, void *buffer, size_t max_bytes, int *out_err) {
    HANDLE h = (HANDLE)client.raw;
    if (h == INVALID_HANDLE_VALUE || !buffer || max_bytes == 0) {
        if (out_err) *out_err = EINVAL;
        return -1;
    }
    OVERLAPPED ov;
    ZeroMemory(&ov, sizeof(ov));
    ov.hEvent = CreateEventW(NULL, TRUE, FALSE, NULL);
    if (!ov.hEvent) {
        if (out_err) *out_err = (int)GetLastError();
        return -1;
    }
    DWORD read_bytes = 0;
    DWORD to_read = (max_bytes > 0x7FFFFFFF) ? 0x7FFFFFFF : (DWORD)max_bytes;
    BOOL ok = ReadFile(h, buffer, to_read, &read_bytes, &ov);
    DWORD err = ok ? ERROR_SUCCESS : GetLastError();
    if (!ok && err == ERROR_IO_PENDING) {
        if (!GetOverlappedResult(h, &ov, &read_bytes, TRUE)) {
            err = GetLastError();
        } else {
            err = ERROR_SUCCESS;
        }
    }
    CloseHandle(ov.hEvent);
    if (err == ERROR_BROKEN_PIPE || err == ERROR_HANDLE_EOF) {
        return 0;
    }
    if (err != ERROR_SUCCESS) {
        if (out_err) *out_err = (int)err;
        return -1;
    }
    return (intptr_t)read_bytes;
}

int rpce_ipc_write_all(rpce_ipc_handle_t client, const void *buffer, size_t length) {
    HANDLE h = (HANDLE)client.raw;
    if (h == INVALID_HANDLE_VALUE || (!buffer && length > 0)) return EINVAL;
    const uint8_t *ptr = (const uint8_t *)buffer;
    size_t offset = 0;
    while (offset < length) {
        OVERLAPPED ov;
        ZeroMemory(&ov, sizeof(ov));
        ov.hEvent = CreateEventW(NULL, TRUE, FALSE, NULL);
        if (!ov.hEvent) return (int)GetLastError();
        DWORD written = 0;
        size_t remaining = length - offset;
        DWORD chunk = (remaining > 0x7FFFFFFF) ? 0x7FFFFFFF : (DWORD)remaining;
        BOOL ok = WriteFile(h, ptr + offset, chunk, &written, &ov);
        DWORD err = ok ? ERROR_SUCCESS : GetLastError();
        if (!ok && err == ERROR_IO_PENDING) {
            if (!GetOverlappedResult(h, &ov, &written, TRUE)) {
                err = GetLastError();
            } else {
                err = ERROR_SUCCESS;
            }
        }
        CloseHandle(ov.hEvent);
        if (err != ERROR_SUCCESS) {
            return (int)err;
        }
        offset += (size_t)written;
    }
    return 0;
}

void rpce_ipc_shutdown(rpce_ipc_handle_t handle) {
    HANDLE h = (HANDLE)handle.raw;
    if (h != NULL && h != INVALID_HANDLE_VALUE) {
        (void)CancelIoEx(h, NULL);
    }
}

void rpce_ipc_close(rpce_ipc_handle_t handle) {
    HANDLE h = (HANDLE)handle.raw;
    if (h != NULL && h != INVALID_HANDLE_VALUE) {
        CancelIoEx(h, NULL);
        CloseHandle(h);
    }
}

int rpce_ipc_stop_signal_create(rpce_ipc_handle_t *out_wait_handle, rpce_ipc_handle_t *out_trigger_handle) {
    HANDLE ev = CreateEventW(NULL, TRUE, FALSE, NULL);
    if (!ev) return (int)GetLastError();
    out_wait_handle->raw = (intptr_t)ev;
    out_trigger_handle->raw = (intptr_t)ev;
    return 0;
}

void rpce_ipc_stop_signal_trigger(rpce_ipc_handle_t trigger_handle) {
    HANDLE ev = (HANDLE)trigger_handle.raw;
    if (ev != NULL && ev != INVALID_HANDLE_VALUE) {
        SetEvent(ev);
    }
}

void rpce_ipc_stop_signal_close(rpce_ipc_handle_t wait_handle, rpce_ipc_handle_t trigger_handle) {
    (void)trigger_handle;
    HANDLE ev = (HANDLE)wait_handle.raw;
    if (ev != NULL && ev != INVALID_HANDLE_VALUE) {
        CloseHandle(ev);
    }
}

int rpce_kill_signal_trigger_path(const char *path_or_event_name) {
    if (!path_or_event_name) return EINVAL;
    wchar_t *wide = rpce_utf8_to_wide_ipc(path_or_event_name);
    if (!wide) return ENOMEM;
    HANDLE ev = OpenEventW(EVENT_MODIFY_STATE, FALSE, wide);
    if (!ev) {
        PSECURITY_DESCRIPTOR sd = NULL;
        SECURITY_ATTRIBUTES sa;
        LPSECURITY_ATTRIBUTES psa = NULL;
        if (rpce_build_owner_only_sd(&sd)) {
            ZeroMemory(&sa, sizeof(sa));
            sa.nLength = sizeof(sa);
            sa.lpSecurityDescriptor = sd;
            sa.bInheritHandle = FALSE;
            psa = &sa;
        }
        ev = CreateEventW(psa, TRUE, TRUE, wide);
        if (sd) LocalFree(sd);
    } else {
        SetEvent(ev);
    }
    free(wide);
    if (!ev) return (int)GetLastError();
    CloseHandle(ev);
    return 0;
}

int rpce_kill_signal_wait(const char *path_or_event_name, rpce_ipc_handle_t stop_wait_handle, uint32_t poll_ms) {
    (void)poll_ms;
    if (!path_or_event_name) return EINVAL;
    wchar_t *wide = rpce_utf8_to_wide_ipc(path_or_event_name);
    if (!wide) return ENOMEM;
    PSECURITY_DESCRIPTOR sd = NULL;
    SECURITY_ATTRIBUTES sa;
    LPSECURITY_ATTRIBUTES psa = NULL;
    if (rpce_build_owner_only_sd(&sd)) {
        ZeroMemory(&sa, sizeof(sa));
        sa.nLength = sizeof(sa);
        sa.lpSecurityDescriptor = sd;
        sa.bInheritHandle = FALSE;
        psa = &sa;
    }
    HANDLE ev = CreateEventW(psa, TRUE, FALSE, wide);
    if (sd) LocalFree(sd);
    free(wide);
    if (!ev) return (int)GetLastError();

    HANDLE handles[2] = { ev, (HANDLE)stop_wait_handle.raw };
    DWORD count = (stop_wait_handle.raw != 0 && stop_wait_handle.raw != (intptr_t)INVALID_HANDLE_VALUE) ? 2 : 1;
    DWORD rc = WaitForMultipleObjects(count, handles, FALSE, INFINITE);
    CloseHandle(ev);
    if (rc == WAIT_OBJECT_0) return 0; // killed
    if (rc == WAIT_OBJECT_0 + 1) return 1; // stopped
    return (int)GetLastError();
}

static BOOL WINAPI rpce_win_console_ctrl_handler(DWORD ctrl_type) {
    switch (ctrl_type) {
        case CTRL_C_EVENT:
        case CTRL_BREAK_EVENT:
        case CTRL_CLOSE_EVENT:
        case CTRL_SHUTDOWN_EVENT:
            atomic_store(&g_rpce_daemon_shutdown_requested, true);
            return TRUE;
        default:
            return FALSE;
    }
}

void rpce_daemon_shutdown_signal_install(void) {
    atomic_store(&g_rpce_daemon_shutdown_requested, false);
    SetConsoleCtrlHandler(rpce_win_console_ctrl_handler, TRUE);
}

bool rpce_daemon_shutdown_signal_requested(void) {
    return atomic_load(&g_rpce_daemon_shutdown_requested);
}

void rpce_daemon_shutdown_signal_reset(void) {
    atomic_store(&g_rpce_daemon_shutdown_requested, false);
}

void rpce_daemon_shutdown_signal_restore(void) {
    SetConsoleCtrlHandler(rpce_win_console_ctrl_handler, FALSE);
}

#else /* POSIX (macOS + Linux) */

#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE
#endif

#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

#if defined(__linux__)
#include <sys/inotify.h>
#endif

static void rpce_configure_socket_fd(int fd) {
    int flags = fcntl(fd, F_GETFD);
    if (flags >= 0) {
        (void)fcntl(fd, F_SETFD, flags | FD_CLOEXEC);
    }
#if defined(SO_NOSIGPIPE)
    int one = 1;
    (void)setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
#endif
}

static bool rpce_endpoint_has_live_listener(const char *path) {
    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    if (strlen(path) >= sizeof(addr.sun_path)) {
        return false;
    }
    int probe = socket(AF_UNIX, SOCK_STREAM, 0);
    if (probe < 0) return false;
    rpce_configure_socket_fd(probe);
    addr.sun_family = AF_UNIX;
    strncpy(addr.sun_path, path, sizeof(addr.sun_path) - 1);
    int rc = connect(probe, (struct sockaddr *)&addr, sizeof(addr));
    close(probe);
    return rc == 0;
}

int rpce_ipc_listen(const char *endpoint, int backlog, rpce_ipc_handle_t *out_server) {
    if (!endpoint || !out_server) return EINVAL;

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    if (strlen(endpoint) >= sizeof(addr.sun_path)) {
        return ENAMETOOLONG;
    }

    struct stat st;
    if (lstat(endpoint, &st) == 0) {
        if (!S_ISSOCK(st.st_mode)) {
            return EEXIST;
        }
        if (rpce_endpoint_has_live_listener(endpoint)) {
            return EADDRINUSE;
        }
        (void)unlink(endpoint);
    }

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return errno;
    rpce_configure_socket_fd(fd);

    addr.sun_family = AF_UNIX;
    strncpy(addr.sun_path, endpoint, sizeof(addr.sun_path) - 1);

    mode_t prev_umask = umask(0077);
    int bind_rc = bind(fd, (struct sockaddr *)&addr, sizeof(addr));
    int bind_err = errno;
    (void)umask(prev_umask);
    if (bind_rc != 0) {
        close(fd);
        return bind_err;
    }
    (void)chmod(endpoint, 0600);

    if (listen(fd, backlog > 0 ? backlog : 64) != 0) {
        int listen_err = errno;
        close(fd);
        (void)unlink(endpoint);
        return listen_err;
    }

    out_server->raw = (intptr_t)fd;
    return 0;
}

int rpce_ipc_accept(
    rpce_ipc_handle_t *server_inout,
    const char *endpoint,
    rpce_ipc_handle_t stop_signal,
    rpce_ipc_handle_t *out_client,
    rpce_ipc_peer_info_t *out_peer
) {
    (void)endpoint;
    if (!server_inout || !out_client) return EINVAL;
    int listen_fd = (int)server_inout->raw;
    if (listen_fd < 0) return EINVAL;
    int stop_fd = (int)stop_signal.raw;

    while (true) {
        struct pollfd fds[2];
        fds[0].fd = listen_fd;
        fds[0].events = POLLIN;
        fds[0].revents = 0;
        nfds_t nfds = 1;
        if (stop_fd >= 0) {
            fds[1].fd = stop_fd;
            fds[1].events = POLLIN;
            fds[1].revents = 0;
            nfds = 2;
        }

        int rc = poll(fds, nfds, -1);
        if (rc < 0) {
            if (errno == EINTR) continue;
            return errno;
        }
        if (nfds == 2 && (fds[1].revents & (POLLIN | POLLHUP | POLLERR))) {
            return 1; // stopped
        }
        if (fds[0].revents & (POLLERR | POLLNVAL | POLLHUP)) {
            return 1;
        }
        if (!(fds[0].revents & POLLIN)) {
            continue;
        }

        int client_fd = accept(listen_fd, NULL, NULL);
        if (client_fd < 0) {
            if (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK) continue;
            return errno;
        }
        rpce_configure_socket_fd(client_fd);

        rpce_ipc_peer_info_t peer;
        memset(&peer, 0, sizeof(peer));
#if defined(__APPLE__)
        uid_t euid = 0;
        gid_t egid = 0;
        if (getpeereid(client_fd, &euid, &egid) == 0) {
            peer.uid = (uint32_t)euid;
            peer.has_uid = true;
        }
        pid_t peer_pid = 0;
        socklen_t pid_len = sizeof(peer_pid);
        if (getsockopt(client_fd, SOL_LOCAL, LOCAL_PEERPID, &peer_pid, &pid_len) == 0) {
            peer.pid = (int32_t)peer_pid;
            peer.has_pid = true;
        }
#elif defined(__linux__)
        struct ucred cred;
        socklen_t cred_len = sizeof(cred);
        if (getsockopt(client_fd, SOL_SOCKET, SO_PEERCRED, &cred, &cred_len) == 0) {
            peer.pid = (int32_t)cred.pid;
            peer.uid = (uint32_t)cred.uid;
            peer.has_pid = true;
            peer.has_uid = true;
        }
#endif
        if (peer.has_uid && peer.uid != (uint32_t)geteuid()) {
            close(client_fd);
            continue;
        }

        out_client->raw = (intptr_t)client_fd;
        if (out_peer) {
            *out_peer = peer;
        }
        return 0;
    }
}

int rpce_ipc_connect(const char *endpoint, uint32_t timeout_ms, rpce_ipc_handle_t *out_client) {
    (void)timeout_ms;
    if (!endpoint || !out_client) return EINVAL;

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    if (strlen(endpoint) >= sizeof(addr.sun_path)) {
        return ENAMETOOLONG;
    }

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return errno;
    rpce_configure_socket_fd(fd);

    addr.sun_family = AF_UNIX;
    strncpy(addr.sun_path, endpoint, sizeof(addr.sun_path) - 1);

    while (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        if (errno == EINTR) continue;
        int err = errno;
        close(fd);
        return err;
    }

    out_client->raw = (intptr_t)fd;
    return 0;
}

intptr_t rpce_ipc_read(rpce_ipc_handle_t client, void *buffer, size_t max_bytes, int *out_err) {
    int fd = (int)client.raw;
    if (fd < 0 || !buffer || max_bytes == 0) {
        if (out_err) *out_err = EINVAL;
        return -1;
    }
    while (true) {
        ssize_t n = recv(fd, buffer, max_bytes, 0);
        if (n < 0) {
            if (errno == EINTR) continue;
            if (out_err) *out_err = errno;
            return -1;
        }
        return (intptr_t)n;
    }
}

int rpce_ipc_write_all(rpce_ipc_handle_t client, const void *buffer, size_t length) {
    int fd = (int)client.raw;
    if (fd < 0 || (!buffer && length > 0)) return EINVAL;
    const uint8_t *ptr = (const uint8_t *)buffer;
    size_t offset = 0;
    int flags = 0;
#if defined(MSG_NOSIGNAL)
    flags |= MSG_NOSIGNAL;
#endif
    while (offset < length) {
        ssize_t n = send(fd, ptr + offset, length - offset, flags);
        if (n < 0) {
            if (errno == EINTR) continue;
            return errno;
        }
        if (n == 0) {
            return EPIPE;
        }
        offset += (size_t)n;
    }
    return 0;
}

void rpce_ipc_shutdown(rpce_ipc_handle_t handle) {
    int fd = (int)handle.raw;
    if (fd >= 0) {
        (void)shutdown(fd, SHUT_RDWR);
    }
}

void rpce_ipc_close(rpce_ipc_handle_t handle) {
    int fd = (int)handle.raw;
    if (fd >= 0) {
        (void)shutdown(fd, SHUT_RDWR);
        (void)close(fd);
    }
}

int rpce_ipc_stop_signal_create(rpce_ipc_handle_t *out_wait_handle, rpce_ipc_handle_t *out_trigger_handle) {
    int fds[2] = { -1, -1 };
    if (pipe(fds) != 0) return errno;
    rpce_configure_socket_fd(fds[0]);
    rpce_configure_socket_fd(fds[1]);
    out_wait_handle->raw = (intptr_t)fds[0];
    out_trigger_handle->raw = (intptr_t)fds[1];
    return 0;
}

void rpce_ipc_stop_signal_trigger(rpce_ipc_handle_t trigger_handle) {
    int fd = (int)trigger_handle.raw;
    if (fd >= 0) {
        uint8_t byte = 1;
        (void)write(fd, &byte, 1);
    }
}

void rpce_ipc_stop_signal_close(rpce_ipc_handle_t wait_handle, rpce_ipc_handle_t trigger_handle) {
    int rfd = (int)wait_handle.raw;
    int wfd = (int)trigger_handle.raw;
    if (rfd >= 0) (void)close(rfd);
    if (wfd >= 0 && wfd != rfd) (void)close(wfd);
}

int rpce_kill_signal_trigger_path(const char *path_or_event_name) {
    if (!path_or_event_name) return EINVAL;
    int fd = open(path_or_event_name, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
    if (fd < 0) return errno;
    const char payload[] = "kill\n";
    ssize_t ignored = write(fd, payload, sizeof(payload) - 1);
    (void)ignored;
    (void)close(fd);
    return 0;
}

int rpce_kill_signal_wait(const char *path_or_event_name, rpce_ipc_handle_t stop_wait_handle, uint32_t poll_ms) {
    if (!path_or_event_name) return EINVAL;
    int stop_fd = (int)stop_wait_handle.raw;
    int timeout = poll_ms > 0 ? (int)poll_ms : 50;

    while (true) {
        struct stat st;
        if (lstat(path_or_event_name, &st) == 0) {
            return 0; // killed
        }
        if (stop_fd >= 0) {
            struct pollfd pfd;
            pfd.fd = stop_fd;
            pfd.events = POLLIN;
            pfd.revents = 0;
            int rc = poll(&pfd, 1, timeout);
            if (rc > 0 && (pfd.revents & (POLLIN | POLLHUP | POLLERR))) {
                return 1; // stopped
            }
        } else {
            struct timespec ts;
            ts.tv_sec = timeout / 1000;
            ts.tv_nsec = (long)(timeout % 1000) * 1000000L;
            nanosleep(&ts, NULL);
        }
    }
}

static struct sigaction g_prev_sigterm;
static struct sigaction g_prev_sigint;
static atomic_bool g_signal_installed = false;

static void rpce_posix_daemon_signal_handler(int sig) {
    (void)sig;
    atomic_store(&g_rpce_daemon_shutdown_requested, true);
}

void rpce_daemon_shutdown_signal_install(void) {
    atomic_store(&g_rpce_daemon_shutdown_requested, false);
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = rpce_posix_daemon_signal_handler;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = 0;
    (void)sigaction(SIGTERM, &sa, &g_prev_sigterm);
    (void)sigaction(SIGINT, &sa, &g_prev_sigint);
    atomic_store(&g_signal_installed, true);
}

bool rpce_daemon_shutdown_signal_requested(void) {
    return atomic_load(&g_rpce_daemon_shutdown_requested);
}

void rpce_daemon_shutdown_signal_reset(void) {
    atomic_store(&g_rpce_daemon_shutdown_requested, false);
}

void rpce_daemon_shutdown_signal_restore(void) {
    if (atomic_exchange(&g_signal_installed, false)) {
        (void)sigaction(SIGTERM, &g_prev_sigterm, NULL);
        (void)sigaction(SIGINT, &g_prev_sigint, NULL);
    }
}

#endif
