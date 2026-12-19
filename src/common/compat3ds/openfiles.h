/*
 * The files the program holds open. The 3DS refuses an open past a few
 * dozen, for the game and the servers in it alike.
 */
#ifndef XI3DS_OPENFILES_H
#define XI3DS_OPENFILES_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

void xi3ds_file_opened(uintptr_t key, const char *path);
void xi3ds_file_closed(uintptr_t key);
void xi3ds_file_refused(const char *path, int err);
/*
 * Returns the most files open at once so far, and writes one line per file
 * open at that time into out. open gets how many are open at the call.
 */
int xi3ds_files_peak(char* out, size_t n, int* open, int* refused);

#ifdef __cplusplus
}
#endif

#endif
