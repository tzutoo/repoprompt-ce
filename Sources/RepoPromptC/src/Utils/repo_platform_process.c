#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE
#endif

#include "repo_platform_process.h"

#include <errno.h>
#include <stdio.h>
#include <string.h>

#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <fcntl.h>
#include <io.h>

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

int rpce_waitid_probe_exited(int64_t pid, int *out_errno) {
    (void)pid;
    if (out_errno) *out_errno = ENOTSUP;
    return -1;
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
#endif
