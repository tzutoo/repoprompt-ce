#ifndef REPOPROMPT_SESSION_CATALOG_SQLITE_H
#define REPOPROMPT_SESSION_CATALOG_SQLITE_H

// Platform SQLite is the durable transaction engine for the session catalog.
// Keep C declarations in the C target; no first-party bridging header.
// The Windows toolchain's sqlite3.h declares the bind family through the
// loadable-extension api pointer unless SQLITE_CORE is defined; we link
// the vendored amalgamation directly, so always take the direct form.
#if defined(_WIN32) && !defined(SQLITE_CORE)
#define SQLITE_CORE 1
#endif
#include <sqlite3.h>
#include <limits.h>
#include <stddef.h>

#ifndef PATH_MAX
#define PATH_MAX 4096
#endif

// NSURL symlink resolution can retain macOS's /var alias. SQLite NOFOLLOW needs
// the physical parent path, but must never resolve a symlink at the database itself.
int rpce_catalog_resolve_directory(const char *path, char *resolved);

// Create with private permissions atomically. A competing initializer cannot truncate
// an existing catalog between a fileExists check and FileManager.createFile.
int rpce_catalog_create_private(const char *path);

static inline int rpce_catalog_bind_text(sqlite3_stmt *statement, int index, const char *value, int count) {
    return sqlite3_bind_text(statement, index, value, count, SQLITE_TRANSIENT);
}

static inline int rpce_catalog_bind_blob(sqlite3_stmt *statement, int index, const void *value, int count) {
    // SQLite interprets a NULL address as SQL NULL, even for a zero-length Data.
    return count == 0 ? sqlite3_bind_zeroblob(statement, index, 0)
                      : sqlite3_bind_blob(statement, index, value, count, SQLITE_TRANSIENT);
}

#endif
