// libctru has no network interfaces to name: the 3DS has one, and the
// servers never ask for it by name.
#pragma once

#define IF_NAMESIZE 16

#ifdef __cplusplus
extern "C" {
#endif

static inline unsigned int if_nametoindex(const char* name)
{
    (void)name;
    return 0;
}

static inline char* if_indextoname(unsigned int index, char* name)
{
    (void)index;
    (void)name;
    return 0;
}

#ifdef __cplusplus
}
#endif
