#ifndef REPOPROMPT_PLATFORM_WATCHER_H
#define REPOPROMPT_PLATFORM_WATCHER_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Event flags aligned with Apple FSEventStreamEventFlags bitmasks.
enum {
    RPCE_WATCH_FLAG_NONE            = 0x00000000u,
    RPCE_WATCH_FLAG_MUST_SCAN_SUBDIRS = 0x00000001u,
    RPCE_WATCH_FLAG_USER_DROPPED    = 0x00000002u,
    RPCE_WATCH_FLAG_KERNEL_DROPPED  = 0x00000004u,
    RPCE_WATCH_FLAG_ROOT_CHANGED    = 0x00000020u,
    RPCE_WATCH_FLAG_ITEM_CREATED    = 0x00000100u,
    RPCE_WATCH_FLAG_ITEM_REMOVED    = 0x00000200u,
    RPCE_WATCH_FLAG_ITEM_INODE_META = 0x00000400u,
    RPCE_WATCH_FLAG_ITEM_RENAMED    = 0x00000800u,
    RPCE_WATCH_FLAG_ITEM_MODIFIED   = 0x00001000u,
    RPCE_WATCH_FLAG_ITEM_IS_FILE    = 0x00010000u,
    RPCE_WATCH_FLAG_ITEM_IS_DIR     = 0x00020000u,
    RPCE_WATCH_FLAG_ITEM_IS_SYMLINK = 0x00040000u
};

typedef struct rpce_watch_event {
    const char *path;
    uint32_t flags;
    uint64_t event_id;
} rpce_watch_event_t;

typedef void (*rpce_watch_callback_t)(
    void *context,
    const rpce_watch_event_t *events,
    size_t count
);

typedef struct rpce_watcher rpce_watcher_t;

// Start a recursive directory watcher on root_path (UTF-8).
// Returns NULL on failure or unsupported platform (macOS uses FSEventStream).
rpce_watcher_t *rpce_watcher_start(
    const char *root_path,
    uint64_t initial_event_id,
    rpce_watch_callback_t callback,
    void *context
);

// Return the latest monotonic event ID delivered by this watcher.
uint64_t rpce_watcher_latest_event_id(rpce_watcher_t *watcher);

// Stop and destroy the watcher, joining its background thread before returning.
void rpce_watcher_stop(rpce_watcher_t *watcher);

#ifdef __cplusplus
}
#endif

#endif /* REPOPROMPT_PLATFORM_WATCHER_H */
