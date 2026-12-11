// The 3DS has no mmap(). SQLite's Unix layer falls back to reading the
// file when mmap fails, and the lite server keeps WAL's index in memory
// (locking_mode EXCLUSIVE), so these stubs only ever fail.
#pragma once

#include <stddef.h>
#include <sys/types.h>

#define PROT_NONE 0
#define PROT_READ 1
#define PROT_WRITE 2
#define MAP_SHARED 1
#define MAP_PRIVATE 2
#define MAP_FAILED ((void*)-1)

#ifdef __cplusplus
extern "C" {
#endif

static inline void* mmap(void* addr, size_t len, int prot, int flags, int fd, off_t off)
{
    (void)addr;
    (void)len;
    (void)prot;
    (void)flags;
    (void)fd;
    (void)off;
    return MAP_FAILED;
}

static inline int munmap(void* addr, size_t len)
{
    (void)addr;
    (void)len;
    return -1;
}

static inline void* mremap(void* addr, size_t old_len, size_t new_len, int flags, ...)
{
    (void)addr;
    (void)old_len;
    (void)new_len;
    (void)flags;
    return MAP_FAILED;
}

#ifdef __cplusplus
}
#endif
