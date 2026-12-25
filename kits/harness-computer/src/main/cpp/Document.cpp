#include <napi/native_api.h>
#include <cerrno>
#include <cstring>
#include <fcntl.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>

namespace {
constexpr size_t LIMIT = 8192;

bool Matches(int fd, const void *data, size_t size)
{
    struct stat st {};
    char buffer[LIMIT];
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_nlink != 1 || st.st_size != size) return false;
    return size == 0 || (pread(fd, buffer, size, 0) == static_cast<ssize_t>(size) && !memcmp(data, buffer, size));
}

bool Replace(int fd, const void *data, size_t size)
{
    return (!size || pwrite(fd, data, size, 0) == static_cast<ssize_t>(size)) &&
        ftruncate(fd, size) == 0 && fsync(fd) == 0 && Matches(fd, data, size);
}

bool SameEntry(int dir, const char *name, int fd)
{
    struct stat entry {}, actual {};
    return fstatat(dir, name, &entry, AT_SYMLINK_NOFOLLOW) == 0 && fstat(fd, &actual) == 0 &&
        S_ISREG(entry.st_mode) && entry.st_nlink == 1 && entry.st_ino == actual.st_ino && entry.st_dev == actual.st_dev;
}

// Keep the directory selected by the user pinned. Never truncate until after checking the reviewed bytes.
int Save(int dir, const char *name, bool create, const void *before, size_t oldSize, const void *after, size_t size)
{
    if (dir < 0 || !name[0] || name[0] == '.' || strchr(name, '/') || strchr(name, '\\') ||
        !size || size > LIMIT || oldSize > LIMIT || (create && oldSize)) return 2;
    const int fd = openat(dir, name, O_RDWR | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC |
        (create ? O_CREAT | O_EXCL : 0), 0600);
    if (fd < 0) return (create && errno == EEXIST) ? 1 : (errno == EACCES || errno == EPERM) ? 3 : 2;
    int status = create ? 5 : 2;
    if (flock(fd, LOCK_EX | LOCK_NB) == 0 && SameEntry(dir, name, fd) && Matches(fd, before, oldSize)) {
        if (Replace(fd, after, size)) status = SameEntry(dir, name, fd) ? 0 : 5;
        else status = !create && SameEntry(dir, name, fd) && Replace(fd, before, oldSize) ? 4 : 5;
    }
    if (close(fd) != 0) return 5;
    return status;
}

napi_value WriteDocument(napi_env env, napi_callback_info info)
{
    size_t argc = 5, len = 0, oldSize = 0, size = 0;
    napi_value args[5], result;
    void *before = nullptr, *after = nullptr;
    int32_t dir = -1, status = 2;
    bool create = false;
    char name[256] {};
    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) == napi_ok && argc == 5 &&
        napi_get_value_int32(env, args[0], &dir) == napi_ok &&
        napi_get_value_string_utf8(env, args[1], name, sizeof(name), &len) == napi_ok &&
        len < sizeof(name) - 1 && strlen(name) == len && napi_get_value_bool(env, args[2], &create) == napi_ok &&
        napi_get_arraybuffer_info(env, args[3], &before, &oldSize) == napi_ok &&
        napi_get_arraybuffer_info(env, args[4], &after, &size) == napi_ok) {
        status = Save(dir, name, create, before, oldSize, after, size);
    }
    napi_create_int32(env, status, &result);
    return result;
}
}

void RegisterDocument(napi_env env, napi_value exports)
{
    napi_property_descriptor method = {"writeDocument", nullptr, WriteDocument, nullptr, nullptr, nullptr, napi_default, nullptr};
    napi_define_properties(env, exports, 1, &method);
}
