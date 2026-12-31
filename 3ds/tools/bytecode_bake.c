/*
 * Fills a card's bytecode pack when the card is made, so the 3DS loads each
 * bundled script as LuaJIT bytecode from its first start. Parsing them on
 * the 3DS takes minutes. The pack is the one 3ds/xilocal/bytecode.cpp keeps:
 * cache/server.pack, cache/server.idx and cache/lua.stamp.
 *
 * Bytecode loads only where it was made with the same LuaJIT commit and
 * the same GC64 choice. Build this 32-bit, against the 3DS's LuaJIT source
 * (3ds/make_bytecode.sh does).
 *
 * The bytecode keeps no line or variable names, unless --full is given.
 * Those take heap on the 3DS for each loaded function. Without them an
 * error names no line. The 3DS loads each script under its "@path" name,
 * so a script still knows its own file.
 *
 *   bytecode_bake [--full] <card folder>
 */
#include <errno.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#include <lauxlib.h>
#include <lua.h>
#include <lualib.h>
#include <luajit.h>

#define FNV_OFFSET 0xcbf29ce484222325ULL
#define FNV_PRIME 0x100000001b3ULL

struct entry {
	uint64_t hash;
	uint32_t offset;
	uint32_t size;
};

struct output {
	char *bytes;
	size_t size;
	size_t room;
};

static FILE *bundle;
static struct entry *entries;
static uint32_t count;

static uint64_t fnv1a64(const char *s, uint64_t h)
{
	while (*s) {
		h ^= (unsigned char)*s++;
		h *= FNV_PRIME;
	}
	return h;
}

static uint32_t get32(const unsigned char *p)
{
	return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24;
}

static void put32(unsigned char *p, uint32_t v)
{
	p[0] = v;
	p[1] = v >> 8;
	p[2] = v >> 16;
	p[3] = v >> 24;
}

static void die(const char *what, const char *path)
{
	fprintf(stderr, "bytecode_bake: %s %s: %s\n", what, path,
		strerror(errno));
	exit(1);
}

static void open_bundle(const char *path)
{
	unsigned char head[16];
	uint32_t i;

	bundle = fopen(path, "rb");
	if (!bundle)
		die("cannot open", path);
	if (fread(head, 1, 8, bundle) != 8 || memcmp(head, "XIB1", 4)) {
		fprintf(stderr, "bytecode_bake: %s is no bundle\n", path);
		exit(1);
	}
	count = get32(head + 4);
	entries = calloc(count, sizeof(*entries));
	if (!entries)
		die("no memory for", path);
	for (i = 0; i < count; i++) {
		if (fread(head, 1, 16, bundle) != 16)
			die("cut short:", path);
		entries[i].hash = get32(head) | (uint64_t)get32(head + 4) << 32;
		entries[i].offset = get32(head + 8);
		entries[i].size = get32(head + 12);
	}
}

static const struct entry *find(uint64_t hash)
{
	uint32_t lo = 0, hi = count;

	while (lo < hi) {
		uint32_t mid = lo + (hi - lo) / 2;

		if (entries[mid].hash < hash)
			lo = mid + 1;
		else if (entries[mid].hash > hash)
			hi = mid;
		else
			return &entries[mid];
	}
	return NULL;
}

/* The bundled file at path, with a NUL after it, or NULL. */
static char *read_bundled(const char *path, size_t *size)
{
	const struct entry *e = find(fnv1a64(path, FNV_OFFSET));
	char *bytes;

	if (!e)
		return NULL;
	bytes = malloc(e->size + 1);
	if (!bytes)
		die("no memory for", path);
	if (fseek(bundle, e->offset, SEEK_SET) ||
	    fread(bytes, 1, e->size, bundle) != e->size)
		die("cannot read", path);
	bytes[e->size] = '\0';
	*size = e->size;
	return bytes;
}

static int collect(lua_State *L, const void *p, size_t n, void *data)
{
	struct output *out = data;

	(void)L;
	if (out->size + n > out->room) {
		out->room = (out->size + n) * 2;
		out->bytes = realloc(out->bytes, out->room);
		if (!out->bytes)
			return 1;
	}
	memcpy(out->bytes + out->size, p, n);
	out->size += n;
	return 0;
}

/*
 * Dumps the function on top of the stack into out. string.dump strips; the
 * C API's lua_dump cannot.
 */
static int dump(lua_State *L, struct output *out, int full)
{
	const char *p;
	size_t n;

	if (full)
		return lua_dump(L, collect, out);
	lua_getglobal(L, "string");
	lua_getfield(L, -1, "dump");
	lua_pushvalue(L, -3);
	lua_pushboolean(L, 1);
	if (lua_pcall(L, 2, 1, 0))
		return 1;
	p = lua_tolstring(L, -1, &n);
	if (!p || collect(L, p, n, out))
		return 1;
	lua_pop(L, 2);
	return 0;
}

static void write_all(FILE *f, const void *p, size_t n, const char *path)
{
	if (fwrite(p, 1, n, f) != n)
		die("cannot write", path);
}

static void close_file(FILE *f, const char *path)
{
	if (fclose(f))
		die("cannot write", path);
}

int main(int argc, char **argv)
{
	char path[1024], pack_path[1024], index_path[1024], name[600];
	struct output out = { 0 };
	FILE *pack, *index, *note;
	size_t list_size, stamp_size, size;
	char *list, *text, *line, *next, *bytes;
	unsigned char record[16];
	uint64_t stamp, offset = 0;
	unsigned int made = 0, failed = 0;
	int full = argc == 3 && !strcmp(argv[1], "--full");
	const char *card = argv[argc - 1];
	lua_State *L;

	if (argc != 2 && !full) {
		fprintf(stderr, "usage: %s [--full] <card folder>\n", argv[0]);
		return 2;
	}
	snprintf(path, sizeof(path), "%s/xi.bundle", card);
	open_bundle(path);
	list = read_bundled("xi.bundle.files", &list_size);
	text = read_bundled("xi.bundle.stamp", &stamp_size);
	if (!list || !text) {
		fprintf(stderr, "bytecode_bake: the bundle has no list or stamp\n");
		return 1;
	}
	/* bytecode.cpp reads the stamp's first 128 bytes. */
	if (stamp_size > 128)
		text[128] = '\0';
	stamp = fnv1a64(text, fnv1a64(LUAJIT_VERSION, FNV_OFFSET));

	snprintf(path, sizeof(path), "%s/cache", card);
	if (mkdir(path, 0777) && errno != EEXIST)
		die("cannot make", path);
	snprintf(pack_path, sizeof(pack_path), "%s/server.pack", path);
	snprintf(index_path, sizeof(index_path), "%s/server.idx", path);
	pack = fopen(pack_path, "wb");
	if (!pack)
		die("cannot make", pack_path);
	index = fopen(index_path, "wb");
	if (!index)
		die("cannot make", index_path);

	L = luaL_newstate();
	if (!L) {
		fprintf(stderr, "bytecode_bake: LuaJIT would not start\n");
		return 1;
	}
	luaL_openlibs(L);
	for (line = list; *line; line = next) {
		next = line + strcspn(line, "\n");
		if (*next)
			*next++ = '\0';
		bytes = read_bundled(line, &size);
		if (!bytes)
			continue;
		/* The name the 3DS's own fill gives: "./" and the path. */
		snprintf(name, sizeof(name), "@./%s", line);
		out.size = 0;
		if (luaL_loadbuffer(L, bytes, size, name) ||
		    dump(L, &out, full) || !out.size) {
			fprintf(stderr, "bytecode_bake: %s: %s\n", line,
				lua_isstring(L, -1) ? lua_tostring(L, -1) : "");
			failed++;
		} else {
			if (offset + out.size > UINT32_MAX) {
				fprintf(stderr, "bytecode_bake: pack over 4 GB\n");
				return 1;
			}
			write_all(pack, out.bytes, out.size, pack_path);
			put32(record, fnv1a64(line, FNV_OFFSET) ^ stamp);
			put32(record + 4,
			      (fnv1a64(line, FNV_OFFSET) ^ stamp) >> 32);
			put32(record + 8, offset);
			put32(record + 12, out.size);
			write_all(index, record, sizeof(record), index_path);
			offset += out.size;
			made++;
		}
		lua_settop(L, 0);
		lua_gc(L, LUA_GCCOLLECT, 0);
		free(bytes);
	}
	lua_close(L);
	close_file(pack, pack_path);
	close_file(index, index_path);

	snprintf(path, sizeof(path), "%s/cache/lua.stamp", card);
	note = fopen(path, "wb");
	if (!note)
		die("cannot make", path);
	fprintf(note, "%" PRIu64, stamp);
	close_file(note, path);

	printf("%u scripts, %" PRIu64 " MB of bytecode%s, %u failed (%s)\n",
	       made, offset >> 20, full ? "" : " (stripped)", failed,
	       LUAJIT_VERSION);
	return failed != 0;
}
