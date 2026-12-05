#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE
#endif

#include "repo_platform_watcher.h"

#include <stdlib.h>
#include <string.h>

#if defined(__linux__)

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <sys/inotify.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct rpce_wd_entry {
    int wd;
    char *path;
} rpce_wd_entry_t;

struct rpce_watcher {
    int inotify_fd;
    int stop_pipe[2];
    char *root_path;
    rpce_watch_callback_t callback;
    void *context;
    atomic_uint_fast64_t next_event_id;
    atomic_bool stopping;
    pthread_t thread;
    bool thread_started;
    rpce_wd_entry_t *entries;
    size_t entry_count;
    size_t entry_capacity;
};

static const char *rpce_wd_lookup(const rpce_watcher_t *w, int wd) {
    for (size_t i = 0; i < w->entry_count; i++) {
        if (w->entries[i].wd == wd) return w->entries[i].path;
    }
    return NULL;
}

static void rpce_wd_record(rpce_watcher_t *w, int wd, const char *path) {
    for (size_t i = 0; i < w->entry_count; i++) {
        if (w->entries[i].wd == wd) {
            char *dup = strdup(path);
            if (dup) {
                free(w->entries[i].path);
                w->entries[i].path = dup;
            }
            return;
        }
    }
    if (w->entry_count == w->entry_capacity) {
        size_t next_cap = w->entry_capacity == 0 ? 64 : w->entry_capacity * 2;
        rpce_wd_entry_t *grown = (rpce_wd_entry_t *)realloc(w->entries, next_cap * sizeof(rpce_wd_entry_t));
        if (!grown) return;
        w->entries = grown;
        w->entry_capacity = next_cap;
    }
    char *dup = strdup(path);
    if (!dup) return;
    w->entries[w->entry_count].wd = wd;
    w->entries[w->entry_count].path = dup;
    w->entry_count++;
}

static void rpce_wd_remove(rpce_watcher_t *w, int wd) {
    for (size_t i = 0; i < w->entry_count; i++) {
        if (w->entries[i].wd == wd) {
            free(w->entries[i].path);
            w->entries[i] = w->entries[w->entry_count - 1];
            w->entry_count--;
            return;
        }
    }
}

static void rpce_watch_dir_recursive(rpce_watcher_t *w, const char *dir_path, int depth) {
    if (depth > 64 || atomic_load(&w->stopping)) return;
    uint32_t mask = IN_CREATE | IN_DELETE | IN_MODIFY | IN_ATTRIB
        | IN_MOVED_FROM | IN_MOVED_TO | IN_CLOSE_WRITE
        | IN_DELETE_SELF | IN_MOVE_SELF | IN_DONT_FOLLOW | IN_ONLYDIR;
    int wd = inotify_add_watch(w->inotify_fd, dir_path, mask);
    if (wd < 0) return;
    rpce_wd_record(w, wd, dir_path);

    DIR *dir = opendir(dir_path);
    if (!dir) return;
    struct dirent *ent;
    while ((ent = readdir(dir)) != NULL) {
        if (strcmp(ent->d_name, ".") == 0 || strcmp(ent->d_name, "..") == 0) continue;
        if (strcmp(ent->d_name, ".git") == 0) continue;
        size_t base_len = strlen(dir_path);
        size_t name_len = strlen(ent->d_name);
        size_t need = base_len + 1 + name_len + 1;
        char *child = (char *)malloc(need);
        if (!child) continue;
        if (base_len > 0 && dir_path[base_len - 1] == '/') {
            snprintf(child, need, "%s%s", dir_path, ent->d_name);
        } else {
            snprintf(child, need, "%s/%s", dir_path, ent->d_name);
        }
        struct stat st;
        if (lstat(child, &st) == 0 && S_ISDIR(st.st_mode)) {
            rpce_watch_dir_recursive(w, child, depth + 1);
        }
        free(child);
    }
    closedir(dir);
}

static uint32_t rpce_inotify_mask_to_flags(uint32_t mask) {
    uint32_t flags = 0;
    if (mask & IN_Q_OVERFLOW) flags |= RPCE_WATCH_FLAG_MUST_SCAN_SUBDIRS | RPCE_WATCH_FLAG_KERNEL_DROPPED;
    if (mask & IN_CREATE) flags |= RPCE_WATCH_FLAG_ITEM_CREATED;
    if (mask & (IN_DELETE | IN_DELETE_SELF)) flags |= RPCE_WATCH_FLAG_ITEM_REMOVED;
    if (mask & (IN_MODIFY | IN_CLOSE_WRITE)) flags |= RPCE_WATCH_FLAG_ITEM_MODIFIED;
    if (mask & IN_ATTRIB) flags |= RPCE_WATCH_FLAG_ITEM_INODE_META;
    if (mask & (IN_MOVED_FROM | IN_MOVED_TO | IN_MOVE_SELF)) flags |= RPCE_WATCH_FLAG_ITEM_RENAMED;
    if (mask & IN_ISDIR) {
        flags |= RPCE_WATCH_FLAG_ITEM_IS_DIR;
    } else {
        flags |= RPCE_WATCH_FLAG_ITEM_IS_FILE;
    }
    return flags;
}

static void *rpce_linux_watcher_main(void *arg) {
    rpce_watcher_t *w = (rpce_watcher_t *)arg;
    char buf[65536] __attribute__((aligned(__alignof__(struct inotify_event))));
    struct pollfd pfds[2];
    pfds[0].fd = w->inotify_fd;
    pfds[0].events = POLLIN;
    pfds[1].fd = w->stop_pipe[0];
    pfds[1].events = POLLIN;

    while (!atomic_load(&w->stopping)) {
        int prc = poll(pfds, 2, 250);
        if (prc <= 0) continue;
        if (pfds[1].revents & POLLIN) break;
        if (!(pfds[0].revents & POLLIN)) continue;

        ssize_t len = read(w->inotify_fd, buf, sizeof(buf));
        if (len <= 0) continue;

        size_t cap = 64;
        size_t count = 0;
        rpce_watch_event_t *batch = (rpce_watch_event_t *)malloc(cap * sizeof(rpce_watch_event_t));
        char **owned_paths = (char **)malloc(cap * sizeof(char *));
        if (!batch || !owned_paths) {
            free(batch);
            free(owned_paths);
            continue;
        }

        ssize_t offset = 0;
        while (offset < len) {
            const struct inotify_event *ev = (const struct inotify_event *)(buf + offset);
            offset += (ssize_t)(sizeof(struct inotify_event) + ev->len);
            if (ev->mask & IN_IGNORED) {
                rpce_wd_remove(w, ev->wd);
                continue;
            }
            const char *dir = (ev->mask & IN_Q_OVERFLOW) ? w->root_path : rpce_wd_lookup(w, ev->wd);
            if (!dir) dir = w->root_path;

            char *full_path = NULL;
            if (ev->len > 0 && ev->name[0] != '\0') {
                size_t dlen = strlen(dir);
                size_t nlen = strnlen(ev->name, ev->len);
                size_t need = dlen + 1 + nlen + 1;
                full_path = (char *)malloc(need);
                if (full_path) {
                    if (dlen > 0 && dir[dlen - 1] == '/') {
                        snprintf(full_path, need, "%s%.*s", dir, (int)nlen, ev->name);
                    } else {
                        snprintf(full_path, need, "%s/%.*s", dir, (int)nlen, ev->name);
                    }
                }
            } else {
                full_path = strdup(dir);
            }
            if (!full_path) continue;

            if ((ev->mask & IN_ISDIR) && (ev->mask & (IN_CREATE | IN_MOVED_TO))) {
                rpce_watch_dir_recursive(w, full_path, 0);
            }

            if (count == cap) {
                size_t next_cap = cap * 2;
                rpce_watch_event_t *nb = (rpce_watch_event_t *)realloc(batch, next_cap * sizeof(rpce_watch_event_t));
                char **np = (char **)realloc(owned_paths, next_cap * sizeof(char *));
                if (!nb || !np) {
                    free(full_path);
                    if (nb) batch = nb;
                    if (np) owned_paths = np;
                    break;
                }
                batch = nb;
                owned_paths = np;
                cap = next_cap;
            }

            owned_paths[count] = full_path;
            batch[count].path = full_path;
            batch[count].flags = rpce_inotify_mask_to_flags(ev->mask);
            batch[count].event_id = atomic_fetch_add(&w->next_event_id, 1) + 1;
            count++;
        }

        if (count > 0 && !atomic_load(&w->stopping) && w->callback) {
            w->callback(w->context, batch, count);
        }
        for (size_t i = 0; i < count; i++) free(owned_paths[i]);
        free(owned_paths);
        free(batch);
    }
    return NULL;
}

rpce_watcher_t *rpce_watcher_start(
    const char *root_path,
    uint64_t initial_event_id,
    rpce_watch_callback_t callback,
    void *context
) {
    if (!root_path || !callback) return NULL;
    rpce_watcher_t *w = (rpce_watcher_t *)calloc(1, sizeof(rpce_watcher_t));
    if (!w) return NULL;
    w->inotify_fd = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
    if (w->inotify_fd < 0) {
        free(w);
        return NULL;
    }
    if (pipe2(w->stop_pipe, O_NONBLOCK | O_CLOEXEC) != 0) {
        close(w->inotify_fd);
        free(w);
        return NULL;
    }
    w->root_path = strdup(root_path);
    if (!w->root_path) {
        close(w->stop_pipe[0]);
        close(w->stop_pipe[1]);
        close(w->inotify_fd);
        free(w);
        return NULL;
    }
    w->callback = callback;
    w->context = context;
    atomic_init(&w->next_event_id, initial_event_id == UINT64_MAX ? 0 : initial_event_id);
    atomic_init(&w->stopping, false);

    rpce_watch_dir_recursive(w, w->root_path, 0);
    if (pthread_create(&w->thread, NULL, rpce_linux_watcher_main, w) != 0) {
        rpce_watcher_stop(w);
        return NULL;
    }
    w->thread_started = true;
    return w;
}

uint64_t rpce_watcher_latest_event_id(rpce_watcher_t *watcher) {
    if (!watcher) return 0;
    return (uint64_t)atomic_load(&watcher->next_event_id);
}

void rpce_watcher_stop(rpce_watcher_t *watcher) {
    if (!watcher) return;
    atomic_store(&watcher->stopping, true);
    char byte = 1;
    (void)write(watcher->stop_pipe[1], &byte, 1);
    if (watcher->thread_started) {
        pthread_join(watcher->thread, NULL);
        watcher->thread_started = false;
    }
    for (size_t i = 0; i < watcher->entry_count; i++) {
        free(watcher->entries[i].path);
    }
    free(watcher->entries);
    free(watcher->root_path);
    close(watcher->stop_pipe[0]);
    close(watcher->stop_pipe[1]);
    close(watcher->inotify_fd);
    free(watcher);
}

#elif defined(_WIN32)

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdio.h>

struct rpce_watcher {
    HANDLE dir_handle;
    HANDLE stop_event;
    HANDLE io_event;
    HANDLE thread;
    char *root_path;
    rpce_watch_callback_t callback;
    void *context;
    volatile LONG64 next_event_id;
    volatile LONG stopping;
};

static DWORD WINAPI rpce_win32_watcher_main(LPVOID arg) {
    rpce_watcher_t *w = (rpce_watcher_t *)arg;
    BYTE buffer[65536];
    const DWORD filter = FILE_NOTIFY_CHANGE_FILE_NAME
        | FILE_NOTIFY_CHANGE_DIR_NAME
        | FILE_NOTIFY_CHANGE_ATTRIBUTES
        | FILE_NOTIFY_CHANGE_SIZE
        | FILE_NOTIFY_CHANGE_LAST_WRITE;

    while (!InterlockedCompareExchange(&w->stopping, 0, 0)) {
        OVERLAPPED ov;
        memset(&ov, 0, sizeof(ov));
        ResetEvent(w->io_event);
        ov.hEvent = w->io_event;

        BOOL ok = ReadDirectoryChangesW(
            w->dir_handle,
            buffer,
            (DWORD)sizeof(buffer),
            TRUE,
            filter,
            NULL,
            &ov,
            NULL
        );
        if (!ok) {
            rpce_watch_event_t ev;
            ev.path = w->root_path;
            ev.flags = RPCE_WATCH_FLAG_MUST_SCAN_SUBDIRS | RPCE_WATCH_FLAG_KERNEL_DROPPED;
            ev.event_id = (uint64_t)InterlockedIncrement64(&w->next_event_id);
            if (!InterlockedCompareExchange(&w->stopping, 0, 0) && w->callback) {
                w->callback(w->context, &ev, 1);
            }
            Sleep(100);
            continue;
        }

        HANDLE waits[2] = { w->io_event, w->stop_event };
        DWORD wait_res = WaitForMultipleObjects(2, waits, FALSE, INFINITE);
        if (wait_res == WAIT_OBJECT_0 + 1) {
            CancelIo(w->dir_handle);
            break;
        }
        if (wait_res != WAIT_OBJECT_0) {
            CancelIo(w->dir_handle);
            break;
        }

        DWORD bytes = 0;
        if (!GetOverlappedResult(w->dir_handle, &ov, &bytes, FALSE)) {
            if (GetLastError() == ERROR_NOTIFY_ENUM_DIR) {
                rpce_watch_event_t ev;
                ev.path = w->root_path;
                ev.flags = RPCE_WATCH_FLAG_MUST_SCAN_SUBDIRS | RPCE_WATCH_FLAG_KERNEL_DROPPED;
                ev.event_id = (uint64_t)InterlockedIncrement64(&w->next_event_id);
                if (!InterlockedCompareExchange(&w->stopping, 0, 0) && w->callback) {
                    w->callback(w->context, &ev, 1);
                }
            }
            continue;
        }
        if (bytes == 0) continue;

        size_t cap = 32;
        size_t count = 0;
        rpce_watch_event_t *batch = (rpce_watch_event_t *)malloc(cap * sizeof(rpce_watch_event_t));
        char **owned_paths = (char **)malloc(cap * sizeof(char *));
        if (!batch || !owned_paths) {
            free(batch);
            free(owned_paths);
            continue;
        }

        BYTE *cursor = buffer;
        for (;;) {
            FILE_NOTIFY_INFORMATION *info = (FILE_NOTIFY_INFORMATION *)cursor;
            int wchars = (int)(info->FileNameLength / sizeof(WCHAR));
            int utf8_len = WideCharToMultiByte(CP_UTF8, 0, info->FileName, wchars, NULL, 0, NULL, NULL);
            if (utf8_len > 0) {
                size_t root_len = strlen(w->root_path);
                char *full = (char *)malloc(root_len + 1 + (size_t)utf8_len + 1);
                if (full) {
                    memcpy(full, w->root_path, root_len);
                    size_t pos = root_len;
                    if (pos > 0 && full[pos - 1] != '\\' && full[pos - 1] != '/') {
                        full[pos++] = '\\';
                    }
                    WideCharToMultiByte(CP_UTF8, 0, info->FileName, wchars, full + pos, utf8_len, NULL, NULL);
                    full[pos + (size_t)utf8_len] = '\0';

                    uint32_t flags = RPCE_WATCH_FLAG_ITEM_IS_FILE;
                    switch (info->Action) {
                        case FILE_ACTION_ADDED: flags |= RPCE_WATCH_FLAG_ITEM_CREATED; break;
                        case FILE_ACTION_REMOVED: flags |= RPCE_WATCH_FLAG_ITEM_REMOVED; break;
                        case FILE_ACTION_MODIFIED: flags |= RPCE_WATCH_FLAG_ITEM_MODIFIED; break;
                        case FILE_ACTION_RENAMED_OLD_NAME:
                        case FILE_ACTION_RENAMED_NEW_NAME:
                            flags |= RPCE_WATCH_FLAG_ITEM_RENAMED;
                            break;
                        default: break;
                    }
                    if (count == cap) {
                        size_t next_cap = cap * 2;
                        rpce_watch_event_t *nb = (rpce_watch_event_t *)realloc(batch, next_cap * sizeof(rpce_watch_event_t));
                        char **np = (char **)realloc(owned_paths, next_cap * sizeof(char *));
                        if (!nb || !np) {
                            free(full);
                            if (nb) batch = nb;
                            if (np) owned_paths = np;
                            break;
                        }
                        batch = nb;
                        owned_paths = np;
                        cap = next_cap;
                    }
                    owned_paths[count] = full;
                    batch[count].path = full;
                    batch[count].flags = flags;
                    batch[count].event_id = (uint64_t)InterlockedIncrement64(&w->next_event_id);
                    count++;
                }
            }
            if (info->NextEntryOffset == 0) break;
            cursor += info->NextEntryOffset;
        }

        if (count > 0 && !InterlockedCompareExchange(&w->stopping, 0, 0) && w->callback) {
            w->callback(w->context, batch, count);
        }
        for (size_t i = 0; i < count; i++) free(owned_paths[i]);
        free(owned_paths);
        free(batch);
    }
    return 0;
}

rpce_watcher_t *rpce_watcher_start(
    const char *root_path,
    uint64_t initial_event_id,
    rpce_watch_callback_t callback,
    void *context
) {
    if (!root_path || !callback) return NULL;
    wchar_t wroot[4096];
    int wlen = MultiByteToWideChar(CP_UTF8, 0, root_path, -1, wroot, 4096);
    if (wlen <= 0) return NULL;

    HANDLE dir = CreateFileW(
        wroot,
        FILE_LIST_DIRECTORY,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        NULL,
        OPEN_EXISTING,
        FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OVERLAPPED,
        NULL
    );
    if (dir == INVALID_HANDLE_VALUE) return NULL;

    rpce_watcher_t *w = (rpce_watcher_t *)calloc(1, sizeof(rpce_watcher_t));
    if (!w) {
        CloseHandle(dir);
        return NULL;
    }
    w->dir_handle = dir;
    w->stop_event = CreateEventW(NULL, TRUE, FALSE, NULL);
    w->io_event = CreateEventW(NULL, TRUE, FALSE, NULL);
    w->root_path = _strdup(root_path);
    w->callback = callback;
    w->context = context;
    w->next_event_id = (initial_event_id == UINT64_MAX) ? 0 : (LONG64)initial_event_id;
    w->stopping = 0;
    if (!w->stop_event || !w->io_event || !w->root_path) {
        rpce_watcher_stop(w);
        return NULL;
    }
    w->thread = CreateThread(NULL, 0, rpce_win32_watcher_main, w, 0, NULL);
    if (!w->thread) {
        rpce_watcher_stop(w);
        return NULL;
    }
    return w;
}

uint64_t rpce_watcher_latest_event_id(rpce_watcher_t *watcher) {
    if (!watcher) return 0;
    return (uint64_t)InterlockedCompareExchange64(&watcher->next_event_id, 0, 0);
}

void rpce_watcher_stop(rpce_watcher_t *watcher) {
    if (!watcher) return;
    InterlockedExchange(&watcher->stopping, 1);
    if (watcher->stop_event) SetEvent(watcher->stop_event);
    if (watcher->thread) {
        WaitForSingleObject(watcher->thread, INFINITE);
        CloseHandle(watcher->thread);
    }
    if (watcher->io_event) CloseHandle(watcher->io_event);
    if (watcher->stop_event) CloseHandle(watcher->stop_event);
    if (watcher->dir_handle && watcher->dir_handle != INVALID_HANDLE_VALUE) CloseHandle(watcher->dir_handle);
    free(watcher->root_path);
    free(watcher);
}

#else /* macOS uses CoreServices FSEventStream directly */

rpce_watcher_t *rpce_watcher_start(
    const char *root_path,
    uint64_t initial_event_id,
    rpce_watch_callback_t callback,
    void *context
) {
    (void)root_path;
    (void)initial_event_id;
    (void)callback;
    (void)context;
    return NULL;
}

uint64_t rpce_watcher_latest_event_id(rpce_watcher_t *watcher) {
    (void)watcher;
    return 0;
}

void rpce_watcher_stop(rpce_watcher_t *watcher) {
    (void)watcher;
}

#endif
