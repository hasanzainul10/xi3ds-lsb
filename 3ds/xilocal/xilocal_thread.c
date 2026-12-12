/*
 * The libctru side of xilocal, apart from the server's headers: their names
 * (u32, BIT) clash with libctru's.
 */
#include <3ds.h>

void xi_local_run(void *arg);

/*
 * The thread the map server runs on (xilocal.cpp): a large stack for Lua,
 * a priority below the client's main thread, and the New 3DS's third core,
 * so that the server's start and its ticks do not hold up the client.
 */
int xi_local_thread(void)
{
	bool n3ds = false;
	s32 prio = 0x30;

	APT_CheckNew3DS(&n3ds);
	svcGetThreadPriority(&prio, CUR_THREAD_HANDLE);
	return threadCreate(xi_local_run, NULL, 1 << 20, prio + 1,
			    n3ds ? 2 : -2, true) != NULL;
}
