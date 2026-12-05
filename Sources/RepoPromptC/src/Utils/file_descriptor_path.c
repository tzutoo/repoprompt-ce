#include "file_descriptor_path.h"

#include <errno.h>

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
#else
    (void)file_descriptor;
    (void)buffer;
    (void)buffer_size;
    errno = ENOTSUP;
    return -1;
#endif
}
