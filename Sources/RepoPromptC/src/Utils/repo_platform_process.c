#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE
#endif

#include "repo_platform_process.h"

#include <errno.h>
#include <stdio.h>
#include <stdarg.h>
#include <string.h>

#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <fcntl.h>
#include <io.h>
#include <stdlib.h>
#include <wchar.h>

int rpce_set_stdio_binary_mode(void) {
    if (_setmode(_fileno(stdin), _O_BINARY) == -1) return errno;
    if (_setmode(_fileno(stdout), _O_BINARY) == -1) return errno;
    return 0;
}

int rpce_socket_peer_credentials(int socket_fd, rpce_peer_credentials_t *out_creds) {
    (void)socket_fd;
    if (out_creds) memset(out_creds, 0, sizeof(*out_creds));
    return ENOTSUP;
}

int rpce_accept_cloexec(int listen_fd) {
    (void)listen_fd;
    errno = ENOTSUP;
    return -1;
}

int rpce_host_memory_bytes(uint64_t *out_total_bytes, uint64_t *out_available_bytes) {
    MEMORYSTATUSEX statex;
    statex.dwLength = sizeof(statex);
    if (!GlobalMemoryStatusEx(&statex)) {
        return (int)GetLastError();
    }
    if (out_total_bytes) *out_total_bytes = (uint64_t)statex.ullTotalPhys;
    if (out_available_bytes) *out_available_bytes = (uint64_t)statex.ullAvailPhys;
    return 0;
}

int rpce_host_open_handle_count(uint32_t *out_count) {
    if (!out_count) return EINVAL;
    DWORD count = 0;
    if (!GetProcessHandleCount(GetCurrentProcess(), &count)) {
        return (int)GetLastError();
    }
    *out_count = (uint32_t)count;
    return 0;
}

/* ---- Windows child-process registry + spawn/wait/terminate ---- */

typedef struct {
    int64_t pid;
    HANDLE handle;
} rpce_child_slot_t;

#define RPCE_CHILD_SLOTS 256
static rpce_child_slot_t rpce_children[RPCE_CHILD_SLOTS];
static CRITICAL_SECTION rpce_children_lock;

static BOOL CALLBACK rpce_init_children_lock(PINIT_ONCE once, PVOID parameter, PVOID *context) {
    (void)once;
    (void)parameter;
    (void)context;
    InitializeCriticalSection(&rpce_children_lock);
    return TRUE;
}

static void rpce_ensure_children_lock(void) {
    static INIT_ONCE once = INIT_ONCE_STATIC_INIT;
    InitOnceExecuteOnce(&once, rpce_init_children_lock, NULL, NULL);
}

/* Caller holds rpce_children_lock. */
static HANDLE rpce_find_child_locked(int64_t pid) {
    for (int i = 0; i < RPCE_CHILD_SLOTS; i++) {
        if (rpce_children[i].pid == pid) return rpce_children[i].handle;
    }
    return NULL;
}

static int rpce_register_child(int64_t pid, HANDLE handle) {
    rpce_ensure_children_lock();
    EnterCriticalSection(&rpce_children_lock);
    int free_index = -1;
    for (int i = 0; i < RPCE_CHILD_SLOTS; i++) {
        if (rpce_children[i].pid == pid) {
            HANDLE stale = rpce_children[i].handle;
            rpce_children[i].handle = handle;
            LeaveCriticalSection(&rpce_children_lock);
            if (stale) CloseHandle(stale);
            return 0;
        }
        if (rpce_children[i].pid == 0 && free_index < 0) free_index = i;
    }
    if (free_index >= 0) {
        rpce_children[free_index].pid = pid;
        rpce_children[free_index].handle = handle;
        LeaveCriticalSection(&rpce_children_lock);
        return 0;
    }
    LeaveCriticalSection(&rpce_children_lock);
    return -1;
}

/* Removes and closes the registered handle for pid, if any. */
static void rpce_unregister_child(int64_t pid) {
    rpce_ensure_children_lock();
    EnterCriticalSection(&rpce_children_lock);
    for (int i = 0; i < RPCE_CHILD_SLOTS; i++) {
        if (rpce_children[i].pid == pid) {
            HANDLE handle = rpce_children[i].handle;
            rpce_children[i].pid = 0;
            rpce_children[i].handle = NULL;
            LeaveCriticalSection(&rpce_children_lock);
            if (handle) CloseHandle(handle);
            return;
        }
    }
    LeaveCriticalSection(&rpce_children_lock);
}

static HANDLE rpce_lookup_child(int64_t pid) {
    rpce_ensure_children_lock();
    EnterCriticalSection(&rpce_children_lock);
    HANDLE handle = rpce_find_child_locked(pid);
    LeaveCriticalSection(&rpce_children_lock);
    return handle;
}

static int rpce_map_last_error(void) {
    switch (GetLastError()) {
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
    case ERROR_SHARING_VIOLATION:
    case ERROR_LOCK_VIOLATION:
        return EBUSY;
    default:
        return EIO;
    }
}

int rpce_windows_process_probe_exited(int64_t pid) {
    if (pid <= 0) {
        errno = EINVAL;
        return -1;
    }
    HANDLE handle = rpce_lookup_child(pid);
    BOOL opened = FALSE;
    if (!handle) {
        handle = OpenProcess(SYNCHRONIZE, FALSE, (DWORD)pid);
        if (!handle) {
            errno = ECHILD;
            return -1;
        }
        opened = TRUE;
    }
    DWORD waited = WaitForSingleObject(handle, 0);
    if (opened) CloseHandle(handle);
    if (waited == WAIT_OBJECT_0) return 1;
    if (waited == WAIT_TIMEOUT) return 0;
    errno = ECHILD;
    return -1;
}

int rpce_waitid_probe_exited(int64_t pid, int *out_errno) {
    if (out_errno) *out_errno = 0;
    int result = rpce_windows_process_probe_exited(pid);
    if (result < 0 && out_errno) *out_errno = errno;
    return result;
}

int rpce_process_alive(int64_t pid) {
    if (pid <= 0) {
        errno = EINVAL;
        return -1;
    }
    HANDLE handle = OpenProcess(SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION, FALSE, (DWORD)pid);
    if (!handle) {
        if (GetLastError() == ERROR_INVALID_PARAMETER) {
            return 0;
        }
        errno = rpce_map_last_error();
        return -1;
    }
    DWORD exit_code = STILL_ACTIVE;
    BOOL queried = GetExitCodeProcess(handle, &exit_code);
    CloseHandle(handle);
    if (!queried) {
        errno = rpce_map_last_error();
        return -1;
    }
    return exit_code == STILL_ACTIVE ? 1 : 0;
}

int rpce_windows_process_wait(int64_t pid, int32_t timeout_ms, int32_t *out_exit_code) {
    if (pid <= 0) {
        errno = EINVAL;
        return -1;
    }
    HANDLE handle = rpce_lookup_child(pid);
    BOOL registered = handle != NULL;
    BOOL opened = FALSE;
    if (!handle) {
        handle = OpenProcess(SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION, FALSE, (DWORD)pid);
        if (!handle) {
            errno = ESRCH;
            return -1;
        }
        opened = TRUE;
    }
    DWORD waited = WaitForSingleObject(handle, timeout_ms < 0 ? INFINITE : (DWORD)timeout_ms);
    if (waited == WAIT_TIMEOUT) {
        if (opened) CloseHandle(handle);
        return 0;
    }
    if (waited != WAIT_OBJECT_0) {
        int mapped = rpce_map_last_error();
        if (opened) CloseHandle(handle);
        errno = mapped;
        return -1;
    }
    DWORD exit_code = STILL_ACTIVE;
    if (!GetExitCodeProcess(handle, &exit_code)) {
        int mapped = rpce_map_last_error();
        if (opened) CloseHandle(handle);
        errno = mapped;
        return -1;
    }
    if (registered) {
        rpce_unregister_child(pid);
    } else if (opened) {
        CloseHandle(handle);
    }
    if (out_exit_code) *out_exit_code = (int32_t)exit_code;
    return 1;
}

int rpce_windows_process_terminate(int64_t pid) {
    if (pid <= 0) {
        errno = EINVAL;
        return -1;
    }
    HANDLE handle = rpce_lookup_child(pid);
    BOOL opened = FALSE;
    if (!handle) {
        handle = OpenProcess(PROCESS_TERMINATE | SYNCHRONIZE, FALSE, (DWORD)pid);
        if (!handle) {
            errno = GetLastError() == ERROR_INVALID_PARAMETER ? ESRCH : EPERM;
            return -1;
        }
        opened = TRUE;
    }
    BOOL ok = TerminateProcess(handle, 1);
    DWORD last_error = ok ? 0 : GetLastError();
    if (opened) CloseHandle(handle);
    if (!ok) {
        errno = last_error == ERROR_INVALID_PARAMETER ? ESRCH : rpce_map_last_error();
        return -1;
    }
    return 0;
}

typedef struct {
    wchar_t *buffer;
    size_t length;
    size_t capacity;
} rpce_wstr_t;

static int rpce_wstr_reserve(rpce_wstr_t *text, size_t extra) {
    size_t needed = text->length + extra + 1;
    if (needed <= text->capacity) return 0;
    size_t capacity = text->capacity ? text->capacity : 64;
    while (capacity < needed) capacity *= 2;
    wchar_t *grown = (wchar_t *)realloc(text->buffer, capacity * sizeof(wchar_t));
    if (!grown) return -1;
    text->buffer = grown;
    text->capacity = capacity;
    return 0;
}

static int rpce_wstr_append(rpce_wstr_t *text, const wchar_t *piece) {
    size_t count = wcslen(piece);
    if (rpce_wstr_reserve(text, count) != 0) return -1;
    memcpy(text->buffer + text->length, piece, count * sizeof(wchar_t));
    text->length += count;
    text->buffer[text->length] = L'\0';
    return 0;
}

static int rpce_wstr_append_char(rpce_wstr_t *text, wchar_t ch) {
    if (rpce_wstr_reserve(text, 1) != 0) return -1;
    text->buffer[text->length++] = ch;
    text->buffer[text->length] = L'\0';
    return 0;
}

/* Standard MSVC command-line quoting for one argument. */
static int rpce_wstr_append_quoted(rpce_wstr_t *text, const wchar_t *arg) {
    int needs_quotes = arg[0] == L'\0';
    for (const wchar_t *p = arg; *p && !needs_quotes; p++) {
        if (*p == L' ' || *p == L'\t' || *p == L'"') needs_quotes = 1;
    }
    if (!needs_quotes) return rpce_wstr_append(text, arg);
    if (rpce_wstr_append_char(text, L'"') != 0) return -1;
    size_t backslashes = 0;
    for (const wchar_t *p = arg;; p++) {
        if (*p == L'\\') {
            backslashes++;
            continue;
        }
        size_t emit = (*p == L'"') ? backslashes * 2 + 1 : backslashes;
        for (size_t i = 0; i < emit; i++) {
            if (rpce_wstr_append_char(text, L'\\') != 0) return -1;
        }
        backslashes = 0;
        if (*p == L'\0') break;
        if (rpce_wstr_append_char(text, *p) != 0) return -1;
    }
    return rpce_wstr_append_char(text, L'"');
}

static wchar_t *rpce_utf8_to_wide(const char *text) {
    if (!text) return NULL;
    int length = MultiByteToWideChar(CP_UTF8, 0, text, -1, NULL, 0);
    if (length <= 0) return NULL;
    wchar_t *wide = (wchar_t *)malloc((size_t)length * sizeof(wchar_t));
    if (!wide) return NULL;
    if (MultiByteToWideChar(CP_UTF8, 0, text, -1, wide, length) != length) {
        free(wide);
        return NULL;
    }
    return wide;
}

/* CRT _dup crashes on _open_osfhandle pipe fds in the Windows test bundle
   (see rpce_dup_cloexec in repo_platform_io.c); duplicate the OS handle. */
static int rpce_dup_fd_via_handle(int fd) {
    HANDLE handle = (HANDLE)_get_osfhandle(fd);
    if (handle == INVALID_HANDLE_VALUE) {
        errno = EBADF;
        return -1;
    }
    HANDLE duplicated_handle = NULL;
    if (!DuplicateHandle(GetCurrentProcess(), handle, GetCurrentProcess(),
                         &duplicated_handle, 0, FALSE, DUPLICATE_SAME_ACCESS)) {
        errno = rpce_map_last_error();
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

/* Temporary diagnostics (RPCE_DIAG_PROBES=1): appends to $RPCE_DIAG_LOG.
   Remove once the Windows poll-loop death is root-caused. */
static void rpce_diag_log(const char *format, ...) {
    const char *enabled = getenv("RPCE_DIAG_PROBES");
    if (!enabled || !enabled[0] || enabled[0] == '0') return;
    const char *path = getenv("RPCE_DIAG_LOG");
    if (!path || !path[0]) path = "rpce-probes.log";
    FILE *log = fopen(path, "a");
    if (!log) return;
    va_list args;
    va_start(args, format);
    vfprintf(log, format, args);
    va_end(args);
    fputc('\n', log);
    fclose(log);
}

int rpce_windows_spawn(const char *command, char *const *arguments, char *const *env_pairs,
                       const char *cwd, int merge_stderr,
                       int32_t *out_pid, int *out_stdin_fd, int *out_stdout_fd, int *out_stderr_fd) {
    if (!command || !out_pid || !out_stdin_fd || !out_stdout_fd || !out_stderr_fd) {
        errno = EINVAL;
        return -1;
    }
    HANDLE stdin_read = NULL, stdin_write = NULL;
    HANDLE stdout_read = NULL, stdout_write = NULL;
    HANDLE stderr_read = NULL, stderr_write = NULL;
    rpce_wstr_t command_line = {0};
    rpce_wstr_t environment = {0};
    wchar_t *wide_command = NULL;
    wchar_t *wide_cwd = NULL;
    PROCESS_INFORMATION process_info;
    ZeroMemory(&process_info, sizeof(process_info));

    SECURITY_ATTRIBUTES inheritable = {sizeof(SECURITY_ATTRIBUTES), NULL, TRUE};
    int failed = 0;
    if (!CreatePipe(&stdin_read, &stdin_write, &inheritable, 0)) failed = 1;
    if (!failed && !CreatePipe(&stdout_read, &stdout_write, &inheritable, 0)) failed = 1;
    if (!failed && !merge_stderr && !CreatePipe(&stderr_read, &stderr_write, &inheritable, 0)) failed = 1;

    if (!failed) {
        SetHandleInformation(stdin_write, HANDLE_FLAG_INHERIT, 0);
        SetHandleInformation(stdout_read, HANDLE_FLAG_INHERIT, 0);
        if (stderr_read) SetHandleInformation(stderr_read, HANDLE_FLAG_INHERIT, 0);
        if (merge_stderr) stderr_write = stdout_write;
    }

    if (!failed) {
        wide_command = rpce_utf8_to_wide(command);
        if (!wide_command) failed = 1;
    }
    if (!failed && rpce_wstr_append_quoted(&command_line, wide_command) != 0) failed = 1;
    for (char *const *arg = arguments; !failed && arg && *arg; arg++) {
        wchar_t *wide_arg = rpce_utf8_to_wide(*arg);
        if (!wide_arg) {
            failed = 1;
            break;
        }
        if (rpce_wstr_append_char(&command_line, L' ') != 0 ||
            rpce_wstr_append_quoted(&command_line, wide_arg) != 0) {
            failed = 1;
        }
        free(wide_arg);
    }

    if (!failed) {
        for (char *const *pair = env_pairs; pair && *pair; pair++) {
            wchar_t *wide_pair = rpce_utf8_to_wide(*pair);
            if (!wide_pair) {
                failed = 1;
                break;
            }
            if (rpce_wstr_append(&environment, wide_pair) != 0 ||
                rpce_wstr_append_char(&environment, L'\0') != 0) {
                failed = 1;
            }
            free(wide_pair);
            if (failed) break;
        }
        if (!failed && rpce_wstr_append_char(&environment, L'\0') != 0) failed = 1;
    }

    if (!failed && cwd) {
        wide_cwd = rpce_utf8_to_wide(cwd);
        if (!wide_cwd) failed = 1;
    }

    BOOL created = FALSE;
    DWORD create_error = 0;
    if (!failed) {
        STARTUPINFOW startup;
        ZeroMemory(&startup, sizeof(startup));
        startup.cb = sizeof(startup);
        startup.dwFlags = STARTF_USESTDHANDLES;
        startup.hStdInput = stdin_read;
        startup.hStdOutput = stdout_write;
        startup.hStdError = stderr_write;
        created = CreateProcessW(NULL, command_line.buffer, NULL, NULL, TRUE,
                                 CREATE_UNICODE_ENVIRONMENT, environment.buffer,
                                 wide_cwd, &startup, &process_info);
        if (!created) create_error = GetLastError();
    }

    /* Child ends are owned by the child now; parent ends transfer to CRT fds below. */
    if (stdin_read) CloseHandle(stdin_read);
    if (stdout_write) CloseHandle(stdout_write);
    if (stderr_write && stderr_write != stdout_write) CloseHandle(stderr_write);

    int result = -1;
    if (!failed && created) {
        DWORD pid = GetProcessId(process_info.hProcess);
        if (process_info.hThread) CloseHandle(process_info.hThread);
        if (pid != 0 && rpce_register_child((int64_t)pid, process_info.hProcess) == 0) {
            int stdin_fd = _open_osfhandle((intptr_t)stdin_write, _O_BINARY);
            rpce_diag_log("[rpce-probe] spawn stdin_fd=%d tid=%lu", stdin_fd, (unsigned long)GetCurrentThreadId());
            int stdout_fd = _open_osfhandle((intptr_t)stdout_read, _O_BINARY);
            rpce_diag_log("[rpce-probe] spawn stdout_fd=%d tid=%lu", stdout_fd, (unsigned long)GetCurrentThreadId());
            int stderr_fd = merge_stderr ? rpce_dup_fd_via_handle(stdout_fd) : _open_osfhandle((intptr_t)stderr_read, _O_BINARY);
            rpce_diag_log("[rpce-probe] spawn stderr_fd=%d pid=%lu tid=%lu", stderr_fd, (unsigned long)pid, (unsigned long)GetCurrentThreadId());
            if (stdin_fd >= 0 && stdout_fd >= 0 && stderr_fd >= 0) {
                *out_pid = (int32_t)pid;
                *out_stdin_fd = stdin_fd;
                *out_stdout_fd = stdout_fd;
                *out_stderr_fd = stderr_fd;
                result = 0;
            } else {
                if (stdin_fd >= 0) _close(stdin_fd);
                if (stdout_fd >= 0) _close(stdout_fd);
                if (stderr_fd >= 0) _close(stderr_fd);
                TerminateProcess(process_info.hProcess, 1);
                rpce_windows_process_wait((int64_t)pid, 5000, NULL);
                errno = EBADF;
            }
        } else {
            TerminateProcess(process_info.hProcess, 1);
            WaitForSingleObject(process_info.hProcess, 5000);
            CloseHandle(process_info.hProcess);
            if (stdin_write) CloseHandle(stdin_write);
            if (stdout_read) CloseHandle(stdout_read);
            if (!merge_stderr && stderr_read) CloseHandle(stderr_read);
            errno = ENOMEM;
        }
    }

    if (result != 0) {
        if (failed) {
            /* Child ends were already closed above; only parent ends remain. */
            if (stdin_write) CloseHandle(stdin_write);
            if (stdout_read) CloseHandle(stdout_read);
            if (!merge_stderr && stderr_read) CloseHandle(stderr_read);
            errno = rpce_map_last_error();
        } else if (!created) {
            if (stdin_write) CloseHandle(stdin_write);
            if (stdout_read) CloseHandle(stdout_read);
            if (!merge_stderr && stderr_read) CloseHandle(stderr_read);
            SetLastError(create_error);
            errno = rpce_map_last_error();
        }
    }

    free(command_line.buffer);
    free(environment.buffer);
    free(wide_command);
    free(wide_cwd);
    return result;
}

int rpce_process_executable_path(int64_t pid, char *out_path, size_t capacity) {
    if (pid <= 0 || !out_path || capacity == 0) return EINVAL;
    HANDLE proc = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, (DWORD)pid);
    if (!proc) return (int)GetLastError();
    wchar_t wbuf[4096];
    DWORD wlen = 4096;
    BOOL ok = QueryFullProcessImageNameW(proc, 0, wbuf, &wlen);
    DWORD err = ok ? 0 : GetLastError();
    CloseHandle(proc);
    if (!ok) return (int)err;
    int utf8_len = WideCharToMultiByte(CP_UTF8, 0, wbuf, (int)wlen, out_path, (int)capacity - 1, NULL, NULL);
    if (utf8_len <= 0) return (int)GetLastError();
    out_path[utf8_len] = '\0';
    return 0;
}

#else /* POSIX: macOS & Linux */

#include <dirent.h>
#include <fcntl.h>
#include <signal.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

#if defined(__APPLE__)
#include <libproc.h>
#include <mach/mach.h>
#include <sys/sysctl.h>
#include <sys/un.h>
#endif

int rpce_set_stdio_binary_mode(void) {
    return 0;
}

int rpce_socket_peer_credentials(int socket_fd, rpce_peer_credentials_t *out_creds) {
    if (socket_fd < 0 || !out_creds) return EINVAL;
    memset(out_creds, 0, sizeof(*out_creds));
    out_creds->pid = -1;

#if defined(__APPLE__)
    uid_t uid = 0;
    gid_t gid = 0;
    if (getpeereid(socket_fd, &uid, &gid) == 0) {
        out_creds->uid = (uint32_t)uid;
        out_creds->has_uid = true;
    }
    pid_t peer_pid = -1;
    socklen_t pid_len = sizeof(peer_pid);
    if (getsockopt(socket_fd, SOL_LOCAL, LOCAL_PEERPID, &peer_pid, &pid_len) == 0 && peer_pid > 0) {
        out_creds->pid = (int64_t)peer_pid;
        out_creds->has_pid = true;
    }
    return (out_creds->has_uid || out_creds->has_pid) ? 0 : (errno ? errno : ENOTSUP);
#elif defined(__linux__)
    struct ucred cred;
    socklen_t len = sizeof(cred);
    if (getsockopt(socket_fd, SOL_SOCKET, SO_PEERCRED, &cred, &len) != 0) {
        return errno ? errno : EIO;
    }
    out_creds->pid = (int64_t)cred.pid;
    out_creds->uid = (uint32_t)cred.uid;
    out_creds->has_pid = cred.pid > 0;
    out_creds->has_uid = true;
    return 0;
#else
    return ENOTSUP;
#endif
}

int rpce_accept_cloexec(int listen_fd) {
#if defined(__linux__)
    return accept4(listen_fd, NULL, NULL, SOCK_CLOEXEC);
#else
    int client = accept(listen_fd, NULL, NULL);
    if (client < 0) return -1;
    int flags = fcntl(client, F_GETFD);
    if (flags >= 0) {
        (void)fcntl(client, F_SETFD, flags | FD_CLOEXEC);
    }
    return client;
#endif
}

int rpce_host_memory_bytes(uint64_t *out_total_bytes, uint64_t *out_available_bytes) {
#if defined(__APPLE__)
    uint64_t total = 0;
    size_t size = sizeof(total);
    if (sysctlbyname("hw.memsize", &total, &size, NULL, 0) != 0) {
        return errno;
    }
    if (out_total_bytes) *out_total_bytes = total;
    if (out_available_bytes) {
        mach_port_t host = mach_host_self();
        vm_size_t page_size = 0;
        host_page_size(host, &page_size);
        vm_statistics64_data_t vm_stat;
        mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
        if (host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&vm_stat, &count) == KERN_SUCCESS) {
            uint64_t avail_pages = (uint64_t)vm_stat.free_count + (uint64_t)vm_stat.inactive_count + (uint64_t)vm_stat.purgeable_count;
            *out_available_bytes = avail_pages * (uint64_t)page_size;
        } else {
            *out_available_bytes = 0;
        }
        mach_port_deallocate(mach_task_self(), host);
    }
    return 0;
#elif defined(__linux__)
    FILE *fp = fopen("/proc/meminfo", "r");
    if (!fp) return errno;
    uint64_t total_kb = 0, avail_kb = 0;
    char line[256];
    while (fgets(line, sizeof(line), fp) != NULL) {
        unsigned long long value = 0;
        if (sscanf(line, "MemTotal: %llu kB", &value) == 1) {
            total_kb = (uint64_t)value;
        } else if (sscanf(line, "MemAvailable: %llu kB", &value) == 1) {
            avail_kb = (uint64_t)value;
        }
    }
    fclose(fp);
    if (out_total_bytes) *out_total_bytes = total_kb * 1024ULL;
    if (out_available_bytes) *out_available_bytes = avail_kb * 1024ULL;
    return 0;
#else
    (void)out_total_bytes;
    (void)out_available_bytes;
    return ENOTSUP;
#endif
}

int rpce_host_open_handle_count(uint32_t *out_count) {
    if (!out_count) return EINVAL;
#if defined(__APPLE__)
    int bytes = proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, NULL, 0);
    if (bytes < 0) return errno ? errno : EIO;
    *out_count = (uint32_t)((size_t)bytes / sizeof(struct proc_fdinfo));
    return 0;
#elif defined(__linux__)
    DIR *dir = opendir("/proc/self/fd");
    if (!dir) return errno;
    uint32_t count = 0;
    struct dirent *entry;
    while ((entry = readdir(dir)) != NULL) {
        if (entry->d_name[0] == '.') continue;
        count++;
    }
    closedir(dir);
    *out_count = count > 0 ? count - 1 : 0; /* exclude dirfd itself */
    return 0;
#else
    return ENOTSUP;
#endif
}

int rpce_process_alive(int64_t pid) {
    if (pid <= 0) {
        errno = EINVAL;
        return -1;
    }
    if (kill((pid_t)pid, 0) == 0) {
        return 1;
    }
    if (errno == ESRCH) {
        return 0;
    }
    return -1;
}

int rpce_waitid_probe_exited(int64_t pid, int *out_errno) {
    if (out_errno) *out_errno = 0;
    if (pid <= 0) {
        if (out_errno) *out_errno = EINVAL;
        return -1;
    }
    for (;;) {
        siginfo_t info;
        memset(&info, 0, sizeof(info));
        int rc = waitid(P_PID, (id_t)pid, &info, WEXITED | WNOHANG | WNOWAIT);
        if (rc == 0) {
            if (info.si_pid != (pid_t)pid) {
                return 0;
            }
            if (info.si_code == CLD_EXITED || info.si_code == CLD_KILLED || info.si_code == CLD_DUMPED) {
                return 1;
            }
            return 0;
        }
        int err = errno;
        if (err == EINTR) {
            continue;
        }
        if (out_errno) *out_errno = err;
        return -1;
    }
}

int rpce_process_executable_path(int64_t pid, char *out_path, size_t capacity) {
    if (pid <= 0 || !out_path || capacity == 0) return EINVAL;
#if defined(__APPLE__)
    int ret = proc_pidpath((int)pid, out_path, (uint32_t)capacity);
    if (ret <= 0) return errno ? errno : ENOENT;
    if ((size_t)ret >= capacity) {
        out_path[capacity - 1] = '\0';
    }
    return 0;
#elif defined(__linux__)
    char link_path[64];
    snprintf(link_path, sizeof(link_path), "/proc/%lld/exe", (long long)pid);
    ssize_t n = readlink(link_path, out_path, capacity - 1);
    if (n <= 0) return errno ? errno : ENOENT;
    out_path[n] = '\0';
    return 0;
#else
    (void)pid;
    (void)out_path;
    (void)capacity;
    return ENOTSUP;
#endif
}

int rpce_windows_spawn(const char *command, char *const *arguments, char *const *env_pairs,
                       const char *cwd, int merge_stderr,
                       int32_t *out_pid, int *out_stdin_fd, int *out_stdout_fd, int *out_stderr_fd) {
    (void)command;
    (void)arguments;
    (void)env_pairs;
    (void)cwd;
    (void)merge_stderr;
    (void)out_pid;
    (void)out_stdin_fd;
    (void)out_stdout_fd;
    (void)out_stderr_fd;
    errno = ENOTSUP;
    return -1;
}

int rpce_windows_process_wait(int64_t pid, int32_t timeout_ms, int32_t *out_exit_code) {
    (void)pid;
    (void)timeout_ms;
    (void)out_exit_code;
    errno = ENOTSUP;
    return -1;
}

int rpce_windows_process_terminate(int64_t pid) {
    (void)pid;
    errno = ENOTSUP;
    return -1;
}

int rpce_windows_process_probe_exited(int64_t pid) {
    (void)pid;
    errno = ENOTSUP;
    return -1;
}
#endif
