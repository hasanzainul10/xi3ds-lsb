/*
 * Serves the card folder's Lua files from xi.bundle (3ds/make_bundle.py).
 *
 * Opening a file on the 3DS's SD card costs a fraction of a second, and the
 * map server reads about 1,600 scripts as it starts. The link wraps fopen()
 * and stat() (-Wl,--wrap): a path found in the bundle is read from the one
 * open bundle file instead. LuaJIT's loadfile and require, and the server's
 * std::filesystem checks, go through these two calls. Other paths, and any
 * file opened to write, reach the SD card as before. The bundle is read
 * only once xi_bundle_open() names its folder: until the servers start, a
 * client's calls pass straight through.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "openfiles.h"

int __real_fclose(FILE *f);
FILE *__real_fopen(const char *path, const char *mode);
int __real_stat(const char *path, struct stat *st);

struct entry {
	uint64_t hash;
	uint32_t offset;
	uint32_t size;
};

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static FILE *bundle;
static struct entry *entries;
static uint32_t count;
static char base[256]; /* the card folder without its device, "/3ds/xiserver/" */

static uint64_t fnv1a64(const char *s)
{
	uint64_t h = 0xcbf29ce484222325ULL;

	while (*s) {
		h ^= (unsigned char)*s++;
		h *= 0x100000001b3ULL;
	}
	return h;
}

/* opens a file of the card, and notes it */
static FILE *card_fopen(const char *path, const char *mode)
{
	FILE *f = __real_fopen(path, mode);

	if (f)
		xi3ds_file_opened((uintptr_t)f, path);
	else
		xi3ds_file_refused(path, errno);
	return f;
}

void xi_bundle_open(const char *dir)
{
	char magic[4], path[300];
	const char *nodev = strchr(dir, ':') ? strchr(dir, ':') + 1 : dir;
	size_t len = strlen(nodev);
	struct entry *index = NULL;
	uint32_t n = 0;

	pthread_mutex_lock(&lock);
	snprintf(base, sizeof(base), "%s%s", nodev,
		 len && nodev[len - 1] == '/' ? "" : "/");
	snprintf(path, sizeof(path), "%s/xi.bundle", dir);
	bundle = card_fopen(path, "rb");
	if (bundle && fread(magic, 1, 4, bundle) == 4 &&
	    memcmp(magic, "XIB1", 4) == 0 && fread(&n, 4, 1, bundle) == 1 &&
	    (index = malloc(sizeof(*index) * n)) &&
	    fread(index, sizeof(*index), n, bundle) == n) {
		/* Other threads look entries up without the lock: it is set
		 * only once whole. */
		count = n;
		__atomic_store_n(&entries, index, __ATOMIC_RELEASE);
	} else {
		free(index);
		if (bundle)
			fclose(bundle);
		bundle = NULL;
	}
	pthread_mutex_unlock(&lock);
}

/* The path relative to the card folder, with "./" and "//" removed. */
static void normalize(const char *path, char *out, size_t size)
{
	const char *p = strchr(path, ':') ? strchr(path, ':') + 1 : path;
	size_t n = 0, baselen = strlen(base);

	if (baselen && strncmp(p, base, baselen) == 0)
		p += baselen;
	while (*p && n + 1 < size) {
		if (p[0] == '.' && p[1] == '/' && (n == 0 || out[n - 1] == '/')) {
			p += 2;
			continue;
		}
		if (p[0] == '/' && (n == 0 || out[n - 1] == '/')) {
			p++;
			continue;
		}
		out[n++] = *p++;
	}
	out[n] = '\0';
}

static const struct entry *find(const char *path)
{
	char rel[512];
	uint64_t h;
	uint32_t lo = 0, hi;

	if (!__atomic_load_n(&entries, __ATOMIC_ACQUIRE))
		return NULL;

	normalize(path, rel, sizeof(rel));
	h = fnv1a64(rel);
	hi = count;
	while (lo < hi) {
		uint32_t mid = lo + (hi - lo) / 2;

		if (entries[mid].hash < h)
			lo = mid + 1;
		else if (entries[mid].hash > h)
			hi = mid;
		else
			return &entries[mid];
	}
	return NULL;
}

int xi_bundle_has(const char *path)
{
	return find(path) != NULL;
}

/* The same for each spelling of a path ("./x", "x"), or 0 without it. */
uint64_t xi_bundle_key(const char *path)
{
	const struct entry *e = find(path);

	return e ? e->hash : 0;
}

/*
 * The bundle holds every Lua file of scripts/, which nothing writes, so a
 * Lua path there that the bundle lacks is not on the card either. Asking
 * the card costs 0.1 s in a folder of a hundred files and over a second in
 * scripts/items, and a zone load asks for hundreds of scripts that do not
 * exist. settings/ and modules/ are left to the card: the player and the
 * game add files there after the bundle is made.
 */
static int bundled_absent(const char *path)
{
	char rel[512];
	size_t n;

	if (!__atomic_load_n(&entries, __ATOMIC_ACQUIRE))
		return 0;
	normalize(path, rel, sizeof(rel));
	n = strlen(rel);
	return n > 4 && strcmp(rel + n - 4, ".lua") == 0 &&
	       strncmp(rel, "scripts/", 8) == 0;
}

/*
 * require() opens a file only to see that it is there, and a script with
 * kept bytecode (bytecode.cpp) is never read. So the text is copied at the
 * first read, not at the open. Without memory for the copy, each read goes
 * to the bundle.
 */
struct memfile {
	char *data;
	size_t size;
	size_t at;
	uint32_t offset; /* in the bundle */
	int tried; /* to copy it */
};

static int bundle_read(uint32_t offset, char *buf, size_t size)
{
	int ok;

	pthread_mutex_lock(&lock);
	ok = fseek(bundle, (long)offset, SEEK_SET) == 0 &&
	     fread(buf, 1, size, bundle) == size;
	pthread_mutex_unlock(&lock);
	return ok;
}

static ssize_t mem_read(void *cookie, char *buf, size_t size)
{
	struct memfile *m = cookie;
	size_t left = m->size - m->at;

	if (size > left)
		size = left;
	if (!size)
		return 0;
	if (!m->tried) {
		m->tried = 1;
		m->data = malloc(m->size);
		if (m->data && !bundle_read(m->offset, m->data, m->size)) {
			free(m->data);
			m->data = NULL;
		}
	}
	if (m->data) {
		memcpy(buf, m->data + m->at, size);
	} else if (!bundle_read(m->offset + m->at, buf, size)) {
		errno = EIO;
		return -1;
	}
	m->at += size;
	return (ssize_t)size;
}

static int mem_seek(void *cookie, _off64_t *offset, int whence)
{
	struct memfile *m = cookie;
	long long to;

	if (whence == SEEK_SET)
		to = *offset;
	else if (whence == SEEK_CUR)
		to = (long long)m->at + *offset;
	else
		to = (long long)m->size + *offset;
	if (to < 0 || to > (long long)m->size)
		return -1;
	m->at = (size_t)to;
	*offset = to;
	return 0;
}

static int mem_close(void *cookie)
{
	struct memfile *m = cookie;

	free(m->data);
	free(m);
	return 0;
}

int __wrap_fclose(FILE *f)
{
	xi3ds_file_closed((uintptr_t)f);
	return __real_fclose(f);
}

FILE *__wrap_fopen(const char *path, const char *mode)
{
	const struct entry *e;
	struct memfile *m;
	FILE *f;
	cookie_io_functions_t io = { mem_read, NULL, mem_seek, mem_close };

	if (mode[0] != 'r' || strchr(mode, '+'))
		return card_fopen(path, mode);
	e = find(path);
	if (!e && bundled_absent(path)) {
		errno = ENOENT;
		return NULL;
	}
	if (!e)
		return card_fopen(path, mode);

	m = malloc(sizeof(*m));
	if (!m)
		return NULL;
	m->data = NULL;
	m->size = e->size;
	m->at = 0;
	m->offset = e->offset;
	m->tried = 0;
	f = fopencookie(m, mode, io);
	if (!f)
		free(m);
	return f;
}

int __wrap_stat(const char *path, struct stat *st)
{
	const struct entry *e = find(path);

	if (!e && bundled_absent(path)) {
		errno = ENOENT;
		return -1;
	}
	if (!e)
		return __real_stat(path, st);
	memset(st, 0, sizeof(*st));
	st->st_mode = S_IFREG | 0444;
	st->st_size = e->size;
	st->st_nlink = 1;
	return 0;
}
