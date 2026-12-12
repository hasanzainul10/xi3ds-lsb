/*
 * POSIX calls the 3DS lacks, for the XI_3DS build.
 *
 * pipe() and socketpair(): asio wakes its select() loop through a pipe, and
 * libctru's select() takes only sockets, so both make a connected pair of
 * loopback TCP sockets.
 */
#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

static int loopback_pair(int fds[2])
{
	struct sockaddr_in addr;
	socklen_t len = sizeof(addr);
	int listener, writer, reader;

	listener = socket(AF_INET, SOCK_STREAM, 0);
	if (listener < 0)
		return -1;

	memset(&addr, 0, sizeof(addr));
	addr.sin_family = AF_INET;
	addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	addr.sin_port = 0;
	if (bind(listener, (struct sockaddr *)&addr, sizeof(addr)) < 0 ||
	    listen(listener, 1) < 0 ||
	    getsockname(listener, (struct sockaddr *)&addr, &len) < 0) {
		close(listener);
		return -1;
	}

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

int pipe(int fds[2])
{
	return loopback_pair(fds);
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

int __real_open(const char *path, int flags, ...);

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
		return __real_open(path, flags, mode);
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
