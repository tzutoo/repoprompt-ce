# SQLite 3.50.4 amalgamation

[Release](https://www.sqlite.org/download.html), public domain
(see `LICENSE` in this directory, copied from the header of `sqlite3.h`).

Vendored unmodified from `sqlite-amalgamation-3500400.zip`
(SHA-256 `1d3049dd0f830a025a53105fc79fd2ab9431aea99e137809d064d8ee8356b032`):

| File | SHA-256 |
| --- | --- |
| `Vendor/SQLite3/sqlite3.c` | `e3f5d6901e7492af4a1fc8c4d745cae84c264942524c3fbfc02b82a5ca8818c8` |
| `Vendor/SQLite3/include/sqlite3.h` | `abd1514e0351f79393d1be882830afdb40a8099e8257f311f0bfdf8486f11bea` |

Linked only on Windows, where no system `sqlite3` is guaranteed. macOS and
Linux keep linking the system `sqlite3` (`RepoPromptC` linker settings).
Compiled by the `CSQLite3` SwiftPM target with `SQLITE_THREADSAFE=1`,
`SQLITE_ENABLE_FTS5`, and `SQLITE_OMIT_LOAD_EXTENSION`.
