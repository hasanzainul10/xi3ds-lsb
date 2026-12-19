/*
 * POSIX calls the 3DS lacks, for the XI_3DS build.
 *
 * pipe(): asio wakes its select() loop through a pipe, and libctru has none.
 * These pipes live in memory, as a device of their own in newlib's file
 * table. memnet.c's select() and poll() wait on them.
 *
 * socketpair() makes a connected pair of loopback TCP sockets.
 */
#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/iosupport.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

#define PIPE_SIZE 4096

void xi3ds_memnet_kick(void);

struct mem_pipe {
	pthread_mutex_t lock;
	unsigned int head, count;
	int ends, writer_open;
	unsigned char buf[PIPE_SIZE];
};

struct pipe_end {
	struct mem_pipe *pipe;
	int writer;
};

/* newlib's struct for each file holds a pointer to its pipe_end. */
static struct pipe_end *end_in(void *file)
{
	return *(struct pipe_end **)file;
}

static int pipe_close(struct _reent *r, void *fd)
{
	struct pipe_end *end = end_in(fd);
	struct mem_pipe *p = end->pipe;
	int last;

	(void)r;
	pthread_mutex_lock(&p->lock);
	if (end->writer)
		p->writer_open = 0;
	last = --p->ends == 0;
	pthread_mutex_unlock(&p->lock);
	free(end);
	xi3ds_memnet_kick();
	if (last) {
		pthread_mutex_destroy(&p->lock);
		free(p);
	}
	return 0;
}

/* Never blocks: an empty pipe with a writer gives EAGAIN. */
static ssize_t pipe_read(struct _reent *r, void *fd, char *ptr, size_t len)
{
	struct pipe_end *end = end_in(fd);
	struct mem_pipe *p = end->pipe;
	size_t n = 0;

	if (end->writer) {
		r->_errno = EBADF;
		return -1;
	}
	pthread_mutex_lock(&p->lock);
	while (n < len && p->count) {
		ptr[n++] = (char)p->buf[p->head];
		p->head = (p->head + 1) % PIPE_SIZE;
		p->count--;
	}
	if (!n && len && p->writer_open) {
		pthread_mutex_unlock(&p->lock);
		r->_errno = EAGAIN;
		return -1;
	}
	pthread_mutex_unlock(&p->lock);
	return (ssize_t)n;
}

static ssize_t pipe_write(struct _reent *r, void *fd, const char *ptr,
			  size_t len)
{
	struct pipe_end *end = end_in(fd);
	struct mem_pipe *p = end->pipe;
	size_t n = 0;

	if (!end->writer) {
		r->_errno = EBADF;
		return -1;
	}
	pthread_mutex_lock(&p->lock);
	while (n < len && p->count < PIPE_SIZE) {
		p->buf[(p->head + p->count) % PIPE_SIZE] = (unsigned char)ptr[n++];
		p->count++;
	}
	pthread_mutex_unlock(&p->lock);
	if (!n && len) {
		r->_errno = EAGAIN;
		return -1;
	}
	xi3ds_memnet_kick();
	return (ssize_t)n;
}

static const devoptab_t pipe_devoptab = {
	.name = "xipipe",
	.structSize = sizeof(struct pipe_end *),
	.close_r = pipe_close,
	.write_r = pipe_write,
	.read_r = pipe_read,
};

static int pipe_device = -1;

static void __attribute__((constructor)) pipe_device_add(void)
{
	pipe_device = AddDevice(&pipe_devoptab);
}

static struct pipe_end *pipe_end_of(int fd)
{
	__handle *handle = __get_handle(fd);

	if (!handle || pipe_device < 0 || (int)handle->device != pipe_device)
		return NULL;
	return end_in(handle->fileStruct);
}

static int pipe_end_open(struct mem_pipe *p, int writer)
{
	struct pipe_end *end = malloc(sizeof(*end));
	int fd = end ? __alloc_handle(pipe_device) : -1;

	if (fd < 0) {
		free(end);
		return -1;
	}
	end->pipe = p;
	end->writer = writer;
	*(struct pipe_end **)__get_handle(fd)->fileStruct = end;
	return fd;
}

int pipe(int fds[2])
{
	struct mem_pipe *p;

	if (pipe_device < 0) {
		errno = ENOSYS;
		return -1;
	}
	p = calloc(1, sizeof(*p));
	if (!p) {
		errno = ENOMEM;
		return -1;
	}
	pthread_mutex_init(&p->lock, NULL);
	p->ends = 2;
	p->writer_open = 1;
	fds[0] = pipe_end_open(p, 0);
	fds[1] = fds[0] < 0 ? -1 : pipe_end_open(p, 1);
	if (fds[1] < 0) {
		if (fds[0] >= 0) {
			free(pipe_end_of(fds[0]));
			__release_handle(fds[0]);
		}
		pthread_mutex_destroy(&p->lock);
		free(p);
		errno = EMFILE;
		return -1;
	}
	return 0;
}

/* 1 when the pipe end is ready, 0 when not, -1 for a file that is no pipe */
int compat3ds_pipe_ready(int fd, int for_write)
{
	struct pipe_end *end = pipe_end_of(fd);
	struct mem_pipe *p;
	int ready;

	if (!end)
		return -1;
	p = end->pipe;
	pthread_mutex_lock(&p->lock);
	ready = for_write ? p->count < PIPE_SIZE :
			    p->count || !p->writer_open;
	pthread_mutex_unlock(&p->lock);
	return ready;
}

/*
 * A console's socket service does not pick a port for a bind to port 0 (an
 * emulator does), so the pairs take ports from their own range.
 */
#define PAIR_PORT_FIRST 47000
#define PAIR_PORT_COUNT 1000

static int pair_listener(struct sockaddr_in *addr)
{
	static unsigned int next;
	int listener, tries;

	for (tries = 0; tries < 64; tries++) {
		listener = socket(AF_INET, SOCK_STREAM, 0);
		if (listener < 0)
			return -1;
		memset(addr, 0, sizeof(*addr));
		addr->sin_family = AF_INET;
		addr->sin_addr.s_addr = htonl(INADDR_LOOPBACK);
		addr->sin_port = htons(PAIR_PORT_FIRST + next++ % PAIR_PORT_COUNT);
		if (bind(listener, (struct sockaddr *)addr, sizeof(*addr)) == 0 &&
		    listen(listener, 1) == 0)
			return listener;
		close(listener);
	}
	return -1;
}

static int loopback_pair(int fds[2])
{
	struct sockaddr_in addr;
	int listener, writer, reader;

	listener = pair_listener(&addr);
	if (listener < 0)
		return -1;

	writer = socket(AF_INET, SOCK_STREAM, 0);
	if (writer < 0 ||
	    connect(writer, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
		if (writer >= 0)
			close(writer);
		close(listener);
		return -1;
	}

	reader = accept(listener, NULL, NULL);
	close(listener);
	if (reader < 0) {
		close(writer);
		return -1;
	}

	fds[0] = reader;
	fds[1] = writer;
	return 0;
}

int socketpair(int domain, int type, int protocol, int sv[2])
{
	(void)domain;
	(void)protocol;
	if (type != SOCK_STREAM) {
		errno = EOPNOTSUPP;
		return -1;
	}
	return loopback_pair(sv);
}

/*
 * The 3DS has no signals: asio's signal code and the servers' handlers
 * register and mask them, and none ever arrives.
 */
#include <signal.h>

int sigaction(int sig, const struct sigaction *act, struct sigaction *old)
{
	(void)sig;
	(void)act;
	if (old)
		memset(old, 0, sizeof(*old));
	return 0;
}

int pthread_sigmask(int how, const sigset_t *set, sigset_t *old)
{
	(void)how;
	(void)set;
	if (old)
		memset(old, 0, sizeof(*old));
	return 0;
}

int pause(void)
{
	for (;;)
		sleep(1);
}

/* No users either: SQLite asks only to skip root's chown. */
uid_t geteuid(void)
{
	return 1000;
}

int fchown(int fd, uid_t owner, gid_t group)
{
	(void)fd;
	(void)owner;
	(void)group;
	return 0;
}

/*
 * Thread-specific data. devkitARM's pthread_key_create() and its kin call
 * these hooks, which libctru leaves out, so asio failed in its static
 * constructors ("tss: Function not implemented"). Values live in __thread
 * storage; key destructors are not run when a thread ends.
 */
#include <pthread.h>
#include <stdint.h>

#define TLS_KEYS 64

static pthread_mutex_t tls_lock = PTHREAD_MUTEX_INITIALIZER;
static unsigned char tls_used[TLS_KEYS];
static __thread const void *tls_value[TLS_KEYS];

int __syscall_tls_create(uint32_t *key, void (*destructor)(void *))
{
	int i;

	(void)destructor;
	pthread_mutex_lock(&tls_lock);
	for (i = 0; i < TLS_KEYS && tls_used[i]; ++i)
		;
	if (i == TLS_KEYS) {
		pthread_mutex_unlock(&tls_lock);
		return EAGAIN;
	}
	tls_used[i] = 1;
	pthread_mutex_unlock(&tls_lock);
	*key = (uint32_t)i;
	return 0;
}

int __syscall_tls_set(uint32_t key, const void *value)
{
	if (key >= TLS_KEYS || !tls_used[key])
		return EINVAL;
	tls_value[key] = value;
	return 0;
}

void *__syscall_tls_get(uint32_t key)
{
	if (key >= TLS_KEYS)
		return NULL;
	return (void *)tls_value[key];
}

int __syscall_tls_delete(uint32_t key)
{
	if (key >= TLS_KEYS)
		return EINVAL;
	pthread_mutex_lock(&tls_lock);
	tls_used[key] = 0;
	pthread_mutex_unlock(&tls_lock);
	return 0;
}

/*
 * Guards for function-local statics. libstdc++'s wait on a condition
 * variable with a recursive mutex, which libctru's pthread_cond_wait does not
 * take: two threads that met at one static threw __concurrence_wait_error.
 * On ARM the guard is an int whose bit 0 says the static is made; bit 8 here
 * says a thread is making it. A thread that finds bit 8 set sleeps rather
 * than yields, as the 3DS never yields to a thread of lower priority.
 */
#define GUARD_DONE 0x001
#define GUARD_BUSY 0x100

int __cxa_guard_acquire(int *guard)
{
	for (;;) {
		int v = __atomic_load_n(guard, __ATOMIC_ACQUIRE);

		if (v & GUARD_DONE)
			return 0;
		if (!(v & GUARD_BUSY) &&
		    __atomic_compare_exchange_n(guard, &v, v | GUARD_BUSY, 0,
						__ATOMIC_ACQ_REL,
						__ATOMIC_ACQUIRE))
			return 1;
		usleep(1000);
	}
}

void __cxa_guard_release(int *guard)
{
	__atomic_store_n(guard, GUARD_DONE, __ATOMIC_RELEASE);
}

void __cxa_guard_abort(int *guard)
{
	__atomic_and_fetch(guard, ~GUARD_BUSY, __ATOMIC_RELEASE);
}

/*
 * /dev/urandom, which bcrypt opens for its salts and the 3DS lacks. The
 * link wraps open() (3ds/xiserver/CMakeLists.txt): for that one path it
 * returns the read end of a pipe() already holding bytes from a xorshift
 * seeded by the time, so bcrypt's own read() and close() work. Salts need
 * to differ, not to be secret.
 */
#include <fcntl.h>
#include <stdarg.h>
#include <time.h>

#include "openfiles.h"

int __real_open(const char *path, int flags, ...);
int __real_close(int fd);

int __wrap_open(const char *path, int flags, ...)
{
	static uint64_t state;
	unsigned char bytes[64];
	int fds[2], mode = 0;
	va_list args;

	if (strcmp(path, "/dev/urandom") != 0 &&
	    strcmp(path, "/dev/random") != 0) {
		if (flags & O_CREAT) {
			va_start(args, flags);
			mode = va_arg(args, int);
			va_end(args);
		}
		fds[0] = __real_open(path, flags, mode);
		if (fds[0] >= 0)
			xi3ds_file_opened((uintptr_t)fds[0] + 1, path);
		else
			xi3ds_file_refused(path, errno);
		return fds[0];
	}

	if (!state)
		state = (uint64_t)time(NULL) * 0x9E3779B97F4A7C15ULL ^
			(uint64_t)clock() << 17 ^ (uintptr_t)&state;
	for (size_t i = 0; i < sizeof(bytes); ++i) {
		state ^= state << 13;
		state ^= state >> 7;
		state ^= state << 17;
		bytes[i] = (unsigned char)(state >> 24);
	}
	if (pipe(fds) != 0)
		return -1;
	if (write(fds[1], bytes, sizeof(bytes)) != (ssize_t)sizeof(bytes)) {
		close(fds[0]);
		close(fds[1]);
		return -1;
	}
	close(fds[1]);
	return fds[0];
}

int __wrap_close(int fd)
{
	xi3ds_file_closed((uintptr_t)fd + 1);
	return __real_close(fd);
}

/*
 * A table of the open files, for the log. A descriptor's key is it plus one,
 * a stream's its address, so the two do not meet.
 */
#define OPEN_MAX_KEPT 128

static pthread_mutex_t files_lock = PTHREAD_MUTEX_INITIALIZER;
static struct open_file {
	uintptr_t key;
	char path[80];
} open_files[OPEN_MAX_KEPT], peak_files[OPEN_MAX_KEPT];
static int open_count, peak_count, refused_count;

void xi3ds_file_opened(uintptr_t key, const char *path)
{
	size_t len = strlen(path);
	int i;

	pthread_mutex_lock(&files_lock);
	for (i = 0; i < OPEN_MAX_KEPT; i++) {
		if (open_files[i].key)
			continue;
		open_files[i].key = key;
		/* the end of a long path says the most */
		if (len >= sizeof(open_files[i].path))
			path += len - sizeof(open_files[i].path) + 1;
		strcpy(open_files[i].path, path);
		if (++open_count > peak_count) {
			peak_count = open_count;
			memcpy(peak_files, open_files, sizeof(peak_files));
		}
		break;
	}
	pthread_mutex_unlock(&files_lock);
}

void xi3ds_file_closed(uintptr_t key)
{
	int i;

	pthread_mutex_lock(&files_lock);
	for (i = 0; i < OPEN_MAX_KEPT; i++) {
		if (open_files[i].key == key) {
			open_files[i].key = 0;
			open_count--;
			break;
		}
	}
	pthread_mutex_unlock(&files_lock);
}

void xi3ds_file_refused(const char *path, int err)
{
	(void)path;
	/* the file system's "out of resource" */
	if ((((uint32_t)err >> 21) & 0x3f) == 3)
		__atomic_add_fetch(&refused_count, 1, __ATOMIC_RELAXED);
}

int xi3ds_files_peak(char *out, size_t n, int *open, int *refused)
{
	size_t at = 0;
	int i, peak;

	if (n)
		out[0] = '\0';
	pthread_mutex_lock(&files_lock);
	for (i = 0; i < OPEN_MAX_KEPT; i++) {
		int len;

		if (!peak_files[i].key || at >= n)
			continue;
		len = snprintf(out + at, n - at, "\n  %s", peak_files[i].path);
		at += len > 0 ? (size_t)len : 0;
	}
	peak = peak_count;
	*open = open_count;
	pthread_mutex_unlock(&files_lock);
	*refused = __atomic_load_n(&refused_count, __ATOMIC_RELAXED);
	return peak;
}
