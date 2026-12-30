#include "file_descriptor_path.h"

#include <errno.h>

#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <io.h>
#include <string.h>
#endif

#if defined(__APPLE__)
#include <fcntl.h>
#include <sys/param.h>
#elif defined(__linux__)
#include <stdio.h>
#include <sys/stat.h>
#include <unistd.h>
#endif

int repo_get_file_descriptor_path(int file_descriptor, char *buffer, size_t buffer_size) {
#if defined(__APPLE__)
    if (buffer == NULL || buffer_size < MAXPATHLEN) {
        errno = EINVAL;
        return -1;
    }
    return fcntl(file_descriptor, F_GETPATH, buffer);
#elif defined(__linux__)
    if (file_descriptor < 0 || buffer == NULL || buffer_size < 2) {
        errno = EINVAL;
        return -1;
    }
    char proc_path[64];
    int written = snprintf(proc_path, sizeof(proc_path), "/proc/self/fd/%d", file_descriptor);
    if (written <= 0 || (size_t)written >= sizeof(proc_path)) {
        errno = EINVAL;
        return -1;
    }
    ssize_t link_len = readlink(proc_path, buffer, buffer_size - 1);
    if (link_len < 0) {
        return -1;
    }
    if ((size_t)link_len >= buffer_size - 1) {
        errno = ENAMETOOLONG;
        return -1;
    }
    buffer[link_len] = '\0';

    struct stat fd_stat;
    struct stat path_stat;
    if (fstat(file_descriptor, &fd_stat) != 0) {
        return -1;
    }
    if (stat(buffer, &path_stat) != 0) {
        return -1;
    }
    if (fd_stat.st_dev != path_stat.st_dev || fd_stat.st_ino != path_stat.st_ino) {
        errno = ESTALE;
        return -1;
    }
    return 0;
#elif defined(_WIN32)
    if (file_descriptor < 0 || buffer == NULL || buffer_size < 2) {
        errno = EINVAL;
        return -1;
    }
    HANDLE handle = (HANDLE)_get_osfhandle(file_descriptor);
    if (handle == INVALID_HANDLE_VALUE) {
        errno = EBADF;
        return -1;
    }
    wchar_t wide_path[4096];
    DWORD length = GetFinalPathNameByHandleW(handle, wide_path, 4096, FILE_NAME_NORMALIZED);
    if (length == 0 || length >= 4096) {
        errno = ENAMETOOLONG;
        return -1;
    }
    /* Strip the extended-length prefix so callers compare plain paths. */
    const wchar_t *plain = wide_path;
    if (length >= 8 && wide_path[0] == L'\\' && wide_path[1] == L'\\' && wide_path[2] == L'?' && wide_path[3] == L'\\' &&
        wide_path[4] == L'U' && wide_path[5] == L'N' && wide_path[6] == L'C' && wide_path[7] == L'\\') {
        /* \\?\UNC\server\share -> \\server\share (best effort via temp shift) */
        memmove(wide_path, wide_path + 8, (length - 8 + 1) * sizeof(wchar_t));
        wide_path[0] = L'\\';
        wide_path[1] = L'\\';
        length -= 6;
    } else if (length >= 4 && wide_path[0] == L'\\' && wide_path[1] == L'\\' && wide_path[2] == L'?' && wide_path[3] == L'\\') {
        plain = wide_path + 4;
        length -= 4;
    }
    int needed = WideCharToMultiByte(CP_UTF8, 0, plain, (int)length, NULL, 0, NULL, NULL);
    if (needed <= 0 || (size_t)needed >= buffer_size) {
        errno = ENAMETOOLONG;
        return -1;
    }
    if (WideCharToMultiByte(CP_UTF8, 0, plain, (int)length, buffer, needed, NULL, NULL) != needed) {
        errno = EIO;
        return -1;
    }
    buffer[needed] = '\0';
    return 0;
#else
    (void)file_descriptor;
    (void)buffer;
    (void)buffer_size;
    errno = ENOTSUP;
    return -1;
#endif
}
