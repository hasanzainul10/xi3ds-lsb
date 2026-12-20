/*
 * The libctru side of xilocal, apart from the server's headers: their names
 * (u32, BIT) clash with libctru's.
 */
#include <3ds.h>
#include <stdlib.h>

void xi_local_run(void *arg);

Thread __real_threadCreate(ThreadFunc entry, void *arg, size_t stack_size,
			   int prio, int core_id, bool detached);

/* set on every thread the servers run on */
static __thread int server_thread;
/* where the map server's thread runs, and its helpers go */
static int server_core = -2;
static s32 server_prio = 0x31;
/* the client's main thread's priority */
static s32 main_prio = 0x30;
static int map_core = -1;
static int helpers_on_core[4];
static int helpers_failed;

struct start {
	ThreadFunc entry;
	void *arg;
};

static void server_start(void *p)
{
	struct start s = *(struct start *)p;

	free(p);
	server_thread = 1;
	s.entry(s.arg);
}

static Thread create_server(ThreadFunc entry, void *arg, size_t stack,
			    int prio, int core, bool detached)
{
	struct start *s = malloc(sizeof(*s));
	Thread t;

	if (!s)
		return NULL;
	s->entry = entry;
	s->arg = arg;
	t = __real_threadCreate(server_start, s, stack, prio, core, detached);
	if (!t)
		free(s);
	return t;
}

/*
 * libctru starts a std::thread or pthread on the main core at the lowest
 * priority. The client's main thread renders on that core at a higher one
 * and does not leave it idle in a zone, so the server's helpers (the world,
 * connect and search loops, the log writer, the task pool) would wait for
 * whole frames, and the map server waits on them. A thread a server thread
 * starts goes where the map server runs instead, just above it, as it
 * mostly sleeps. On the main core that means just above the main thread.
 */
Thread __wrap_threadCreate(ThreadFunc entry, void *arg, size_t stack_size,
			   int prio, int core_id, bool detached)
{
	Thread t;

	if (!server_thread)
		return __real_threadCreate(entry, arg, stack_size, prio,
					   core_id, detached);
	if (server_core >= 0) {
		t = create_server(entry, arg, stack_size, server_prio - 1,
				  server_core, detached);
		if (t) {
			__atomic_add_fetch(&helpers_on_core[server_core], 1,
					   __ATOMIC_RELAXED);
			return t;
		}
	}
	t = create_server(entry, arg, stack_size, main_prio - 1, -2,
			  detached);
	if (t)
		__atomic_add_fetch(&helpers_on_core[0], 1, __ATOMIC_RELAXED);
	else
		__atomic_add_fetch(&helpers_failed, 1, __ATOMIC_RELAXED);
	return t;
}

static void map_start(void *arg)
{
	map_core = svcGetProcessorID();
	xi_local_run(arg);
}

/*
 * The thread the map server runs on (xilocal.cpp): a large stack for Lua,
 * a priority below the client's main thread, and the New 3DS's third core
 * when it takes one, so that the server's start and its ticks do not hold
 * up the client.
 */
int xi_local_thread(void)
{
	bool n3ds = false;

	APT_CheckNew3DS(&n3ds);
	svcGetThreadPriority(&main_prio, CUR_THREAD_HANDLE);
	server_prio = main_prio + 1;
	/* the third core may refuse another thread: then the main core */
	if (n3ds) {
		server_core = 2;
		if (create_server(map_start, NULL, 1 << 20, server_prio, 2,
				  true))
			return 1;
	}
	server_core = -2;
	return create_server(map_start, NULL, 1 << 20, server_prio, -2,
			     true) != NULL;
}

/* where the servers' threads went, for the log */
void xi_local_cores(int *map, int helpers[4], int *failed)
{
	int i;

	*map = map_core;
	for (i = 0; i < 4; i++)
		helpers[i] = __atomic_load_n(&helpers_on_core[i],
					     __ATOMIC_RELAXED);
	*failed = __atomic_load_n(&helpers_failed, __ATOMIC_RELAXED);
}

/*
 * Random bytes from the system. std::random_device gives the same numbers
 * on every start here, so ids and seals would repeat from card to card.
 */
void xi_local_random(void *buf, size_t n)
{
	u8 *out = buf;
	u64 x, z;
	size_t i;

	if (R_SUCCEEDED(psInit())) {
		Result got = PS_GenerateRandomBytes(buf, n);

		psExit();
		if (R_SUCCEEDED(got))
			return;
	}
	x = svcGetSystemTick() ^ (osGetTime() << 20) ^ (uintptr_t)buf;
	for (i = 0; i < n; i++) {
		x += 0x9e3779b97f4a7c15ULL;
		z = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9ULL;
		z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
		out[i] = (u8)(z ^ (z >> 31));
	}
}
