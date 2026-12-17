/*
 * The libctru side of xiserver.3dsx, apart from the server's headers: its
 * names (u32, BIT) clash with theirs.
 */
#include <3ds.h>

#include <malloc.h>
#include <stdarg.h>
#include <stdio.h>

/* The server's start runs deep Lua calls on the main thread. */
u32 __stacksize__ = 1 << 20;

#define SOC_BUFFER_SIZE 0x100000

extern u32 __ctru_heap_size;
extern u32 __ctru_linear_heap_size;

static FILE *boot;

/* A line in sdmc:/3ds/xiserver/boot.txt and on the bottom screen, written
 * at once, so the last one is there whatever stops the program. */
void xi3ds_note(const char *fmt, ...)
{
	va_list args;

	va_start(args, fmt);
	vprintf(fmt, args);
	va_end(args);
	printf("\n");
	if (!boot)
		return;
	va_start(args, fmt);
	vfprintf(boot, fmt, args);
	va_end(args);
	fprintf(boot, "\n");
	fflush(boot);
}

/* Heap in use and the most it has been, in KB, and what the system still
 * has free for the application. */
void xi3ds_mem_note(const char *tag)
{
	static unsigned long peak;
	struct mallinfo mi = mallinfo();
	unsigned long used = (unsigned long)mi.uordblks >> 10;

	if (used > peak)
		peak = used;
	xi3ds_note("mem %s: used %lu KB, peak %lu KB, arena %lu KB, free %lu KB",
		   tag, used, peak, (unsigned long)mi.arena >> 10,
		   (unsigned long)(osGetMemRegionFree(MEMREGION_APPLICATION) >> 10));
}

void xi3ds_platform_init(void)
{
	boot = fopen("sdmc:/3ds/xiserver/boot.txt", "w");
	xi3ds_note("main reached");
	gfxInitDefault();
	consoleInit(GFX_BOTTOM, NULL);
	osSetSpeedupEnable(true);

	xi3ds_note("xiserver: heap %lu KB, linear %lu KB, app free %lu KB",
		   (unsigned long)(__ctru_heap_size >> 10),
		   (unsigned long)(__ctru_linear_heap_size >> 10),
		   (unsigned long)(osGetMemRegionFree(MEMREGION_APPLICATION) >> 10));

	if (socInit(memalign(0x1000, SOC_BUFFER_SIZE), SOC_BUFFER_SIZE) != 0)
		xi3ds_note("socInit failed");
	xi3ds_note("starting the servers");
}

/* One frame of waiting: 0 once the system asks the program to close. */
int xi3ds_main_loop(void)
{
	if (!aptMainLoop())
		return 0;
	gspWaitForVBlank();
	return 1;
}

/* Keeps the last lines on screen until START. */
void xi3ds_platform_wait(void)
{
	xi3ds_note("server stopped, START to exit");
	while (aptMainLoop()) {
		hidScanInput();
		if (hidKeysDown() & KEY_START)
			break;
		gspWaitForVBlank();
	}
	if (boot)
		fclose(boot);
	socExit();
	gfxExit();
}

/*
 * Runs before every other static constructor, so a stop before main can be
 * told apart from one in loading: the line reaches boot0.txt and Azahar's
 * log.
 */
__attribute__((constructor(101))) static void xi3ds_first(void)
{
	static const char msg[] = "xiserver: loaded, static construction next";
	FILE *f = fopen("sdmc:/3ds/xiserver/boot0.txt", "w");

	svcOutputDebugString(msg, sizeof(msg) - 1);
	if (f) {
		fprintf(f, "%s\n", msg);
		fclose(f);
	}
}
