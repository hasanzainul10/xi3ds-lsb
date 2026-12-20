/*
 * A network inside the program, for the offline server (3ds/xilocal): the
 * client and the servers in one app reach each other on 127.0.0.1 without
 * the 3DS's socket service. That service makes no socket at all while the
 * console is not on a Wi-Fi network, even for 127.0.0.1, and its select()
 * does not report everything a PC's does.
 *
 * Once xi3ds_memnet_start() has run, each new AF_INET socket lives here:
 * TCP as byte streams, UDP as datagrams, to 127.0.0.1. A socket that
 * connects or sends to any other address gets a real one in its place
 * (go_real). The link wraps the socket calls (3ds/xiserver/CMakeLists.txt).
 * Calls on the service's own sockets, made before the start, pass straight
 * through.
 *
 * One lock guards all of it. A call that has to wait sleeps on one
 * condition, which every change wakes.
 */
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <poll.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/iosupport.h>
#include <sys/ioctl.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

#ifndef FIONBIO
#define FIONBIO 0x8004667E
#endif
#ifndef FIONREAD
#define FIONREAD 0x4004667F
#endif

/* bytes a stream holds unread before its sender waits */
#define STREAM_MAX (256 * 1024)
/* datagrams a UDP socket holds unread; more are dropped, as UDP may */
#define DGRAM_MAX 256
#define EPHEMERAL_FIRST 49152

/* compat3ds.c's pipes: -1 for a file that is not one */
int compat3ds_pipe_ready(int fd, int for_write);

struct bytes {
	unsigned char *buf;
	size_t start, len, cap;
};

struct dgram {
	struct dgram *next;
	uint16_t from;
	size_t len;
	unsigned char data[];
};

struct msock {
	int type;
	int nonblock;
	uint16_t port, peer_port;
	int listening, connected;
	/* stream: the other end, and whether it sends no more */
	struct msock *peer;
	int eof, rd_shut, wr_shut;
	struct bytes rx;
	/* listening: connections not yet accepted */
	struct msock *pending, *pending_next;
	int npending, backlog;
	/* UDP */
	struct dgram *dg_head, *dg_tail;
	int ndg;
	/* all sockets with a port, to find by it */
	struct msock *bound_next;
};

static pthread_mutex_t net_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t net_cond = PTHREAD_COND_INITIALIZER;
static int net_on;
static int sock_device = -1;
static struct msock *bound;
static uint16_t next_ephemeral = EPHEMERAL_FIRST;

void xi3ds_memnet_start(void)
{
	pthread_mutex_lock(&net_lock);
	net_on = 1;
	pthread_mutex_unlock(&net_lock);
}

/* Wakes every wait: a pipe calls it once it changed. */
void xi3ds_memnet_kick(void)
{
	pthread_mutex_lock(&net_lock);
	pthread_cond_broadcast(&net_cond);
	pthread_mutex_unlock(&net_lock);
}

static long long now_us(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return (long long)t.tv_sec * 1000000 + t.tv_nsec / 1000;
}

/*
 * Waits under net_lock for a change, or at most max_us. Each wait is short,
 * and callers look again after it.
 */
static void wait_change(long long max_us)
{
	struct timespec t;
	long long us = max_us < 0 || max_us > 50000 ? 50000 : max_us;

	clock_gettime(CLOCK_REALTIME, &t);
	t.tv_nsec += (long)(us % 1000000) * 1000;
	t.tv_sec += (time_t)(us / 1000000) + t.tv_nsec / 1000000000;
	t.tv_nsec %= 1000000000;
	pthread_cond_timedwait(&net_cond, &net_lock, &t);
}

static void changed(void)
{
	pthread_cond_broadcast(&net_cond);
}

static int bytes_add(struct bytes *b, const void *p, size_t n)
{
	if (b->start + b->len + n > b->cap && b->start) {
		memmove(b->buf, b->buf + b->start, b->len);
		b->start = 0;
	}
	if (b->len + n > b->cap) {
		size_t cap = b->cap ? b->cap : 4096;
		unsigned char *buf;

		while (cap < b->len + n)
			cap *= 2;
		buf = realloc(b->buf, cap);
		if (!buf)
			return 0;
		b->buf = buf;
		b->cap = cap;
	}
	memcpy(b->buf + b->start + b->len, p, n);
	b->len += n;
	return 1;
}

static size_t bytes_take(struct bytes *b, void *p, size_t n, int peek)
{
	if (n > b->len)
		n = b->len;
	memcpy(p, b->buf + b->start, n);
	if (!peek) {
		b->start += n;
		b->len -= n;
		if (!b->len)
			b->start = 0;
	}
	return n;
}

/* newlib's struct for each file holds a pointer to its msock */
static struct msock *sock_in(void *file)
{
	return *(struct msock **)file;
}

static struct msock *sock_of(int fd)
{
	__handle *handle = __get_handle(fd);

	if (!handle || sock_device < 0 || (int)handle->device != sock_device)
		return NULL;
	return sock_in(handle->fileStruct);
}

static int is_ours(int fd)
{
	return sock_of(fd) || compat3ds_pipe_ready(fd, 0) >= 0;
}

static struct msock *find_bound(int type, uint16_t port, int listening)
{
	struct msock *s;

	for (s = bound; s; s = s->bound_next)
		if (s->type == type && s->port == port &&
		    (!listening || s->listening))
			return s;
	return NULL;
}

static void unbind(struct msock *s)
{
	struct msock **at;

	for (at = &bound; *at; at = &(*at)->bound_next)
		if (*at == s) {
			*at = s->bound_next;
			break;
		}
	s->port = 0;
}

static int bind_port(struct msock *s, uint16_t port)
{
	int tries;

	if (port) {
		if (find_bound(s->type, port, 0))
			return EADDRINUSE;
	} else {
		for (tries = 0; tries < 16384; tries++) {
			port = next_ephemeral++;
			if (next_ephemeral == 0)
				next_ephemeral = EPHEMERAL_FIRST;
			if (!find_bound(s->type, port, 0))
				break;
		}
		if (tries == 16384)
			return EADDRINUSE;
	}
	s->port = port;
	s->bound_next = bound;
	bound = s;
	return 0;
}

/* Frees a socket no file holds any more: its peer sees the end. */
static void sock_free(struct msock *s)
{
	struct dgram *d;

	if (s->peer) {
		s->peer->eof = 1;
		s->peer->peer = NULL;
	}
	while (s->pending) {
		struct msock *p = s->pending;

		s->pending = p->pending_next;
		sock_free(p);
	}
	while ((d = s->dg_head)) {
		s->dg_head = d->next;
		free(d);
	}
	unbind(s);
	free(s->rx.buf);
	free(s);
	changed();
}

static int sock_close(struct _reent *r, void *fd)
{
	(void)r;
	pthread_mutex_lock(&net_lock);
	sock_free(sock_in(fd));
	pthread_mutex_unlock(&net_lock);
	return 0;
}

static ssize_t stream_send(struct msock *s, const void *p, size_t n, int flags);
static ssize_t stream_recv(struct msock *s, void *p, size_t n, int flags);

static ssize_t sock_read(struct _reent *r, void *fd, char *ptr, size_t len)
{
	struct msock *s = sock_in(fd);
	ssize_t n;

	pthread_mutex_lock(&net_lock);
	n = s->type == SOCK_STREAM ? stream_recv(s, ptr, len, 0) : -1;
	if (s->type != SOCK_STREAM)
		errno = EOPNOTSUPP;
	pthread_mutex_unlock(&net_lock);
	if (n < 0)
		r->_errno = errno;
	return n;
}

static ssize_t sock_write(struct _reent *r, void *fd, const char *ptr,
			  size_t len)
{
	struct msock *s = sock_in(fd);
	ssize_t n;

	pthread_mutex_lock(&net_lock);
	n = s->type == SOCK_STREAM ? stream_send(s, ptr, len, 0) : -1;
	if (s->type != SOCK_STREAM)
		errno = EOPNOTSUPP;
	pthread_mutex_unlock(&net_lock);
	if (n < 0)
		r->_errno = errno;
	return n;
}

static const devoptab_t sock_devoptab = {
	.name = "xisock",
	.structSize = sizeof(struct msock *),
	.close_r = sock_close,
	.write_r = sock_write,
	.read_r = sock_read,
};

static void __attribute__((constructor)) sock_device_add(void)
{
	sock_device = AddDevice(&sock_devoptab);
}

/* a file for s, or -1 */
static int sock_file(struct msock *s)
{
	int fd = __alloc_handle(sock_device);

	if (fd >= 0)
		*(struct msock **)__get_handle(fd)->fileStruct = s;
	return fd;
}

static void fill_addr(struct sockaddr *addr, socklen_t *len, uint16_t port)
{
	struct sockaddr_in a;

	if (!addr || !len)
		return;
	memset(&a, 0, sizeof(a));
	a.sin_family = AF_INET;
	a.sin_port = htons(port);
	a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	memcpy(addr, &a, *len < sizeof(a) ? *len : sizeof(a));
	*len = sizeof(a);
}

/* an IPv4 address other than 127.0.0.1 and 0.0.0.0 */
static int is_remote(const struct sockaddr *addr, socklen_t len)
{
	const struct sockaddr_in *a = (const struct sockaddr_in *)addr;
	uint32_t ip;

	if (!addr || len < sizeof(*a) || a->sin_family != AF_INET)
		return 0;
	ip = ntohl(a->sin_addr.s_addr);
	return ip != INADDR_ANY && ip != INADDR_LOOPBACK;
}

/* the port of a 127.0.0.1 address (or of 0.0.0.0), else 0 and an error */
static uint16_t local_port(const struct sockaddr *addr, socklen_t len,
			   int *err)
{
	const struct sockaddr_in *a = (const struct sockaddr_in *)addr;

	if (!addr || len < sizeof(*a) || a->sin_family != AF_INET) {
		*err = EINVAL;
		return 0;
	}
	if (is_remote(addr, len)) {
		*err = ENETUNREACH;
		return 0;
	}
	*err = 0;
	return ntohs(a->sin_port);
}

static int fail(int err)
{
	errno = err;
	return -1;
}

int __real_socket(int domain, int type, int protocol);

/* xilocal.cpp writes it to the card; the error has no text in newlib. */
void __attribute__((weak)) xi3ds_socket_failed(int domain, int type, int err)
{
	(void)domain;
	(void)type;
	(void)err;
}

int __wrap_socket(int domain, int type, int protocol)
{
	struct msock *s;
	int fd, on;

	pthread_mutex_lock(&net_lock);
	on = net_on;
	pthread_mutex_unlock(&net_lock);
	if (!on || domain != AF_INET) {
		fd = __real_socket(domain, type, protocol);
		if (fd < 0)
			xi3ds_socket_failed(domain, type, errno);
		return fd;
	}
	if (type != SOCK_STREAM && type != SOCK_DGRAM)
		return fail(EPROTONOSUPPORT);
	s = calloc(1, sizeof(*s));
	if (!s)
		return fail(ENOMEM);
	s->type = type;
	fd = sock_file(s);
	if (fd < 0) {
		free(s);
		return fail(EMFILE);
	}
	return fd;
}

/*
 * A socket on the 3DS's own network, for a host outside the program (a
 * friend's world). The other calls pass it through, as it is not an msock.
 */
int xi3ds_real_socket(int domain, int type, int protocol)
{
	int fd = __real_socket(domain, type, protocol);

	if (fd < 0)
		xi3ds_socket_failed(domain, type, errno);
	return fd;
}

int __real_bind(int fd, const struct sockaddr *addr, socklen_t len);
int __real_fcntl(int fd, int cmd, ...);

/*
 * Puts a real socket behind fd in place of its msock, when the program
 * talks to a host outside it (a friend's world). The msock must not be
 * connected yet. It keeps the msock's port where it can, and its
 * blocking mode. The other calls then pass fd through.
 */
static int go_real(int fd, struct msock *s)
{
	struct sockaddr_in a;
	int rfd, err;

	pthread_mutex_lock(&net_lock);
	err = s->connected || s->listening || s->peer ? EISCONN : 0;
	pthread_mutex_unlock(&net_lock);
	if (err)
		return fail(err);
	rfd = __real_socket(AF_INET, s->type, 0);
	if (rfd < 0) {
		xi3ds_socket_failed(AF_INET, s->type, errno);
		return -1;
	}
	if (s->nonblock)
		__real_fcntl(rfd, F_SETFL, O_NONBLOCK);
	if (s->port) {
		memset(&a, 0, sizeof(a));
		a.sin_family = AF_INET;
		a.sin_port = htons(s->port);
		__real_bind(rfd, (struct sockaddr *)&a, sizeof(a));
	}
	/* fd now shares rfd's handle; its msock is closed and freed */
	if (dup2(rfd, fd) < 0) {
		err = errno;
		close(rfd);
		return fail(err);
	}
	close(rfd);
	return 0;
}

int __wrap_bind(int fd, const struct sockaddr *addr, socklen_t len)
{
	struct msock *s = sock_of(fd);
	int err;
	uint16_t port;

	if (!s)
		return __real_bind(fd, addr, len);
	port = local_port(addr, len, &err);
	if (err)
		return fail(err);
	pthread_mutex_lock(&net_lock);
	err = s->port ? EINVAL : bind_port(s, port);
	pthread_mutex_unlock(&net_lock);
	return err ? fail(err) : 0;
}

int __real_listen(int fd, int backlog);

int __wrap_listen(int fd, int backlog)
{
	struct msock *s = sock_of(fd);
	int err = 0;

	if (!s)
		return __real_listen(fd, backlog);
	pthread_mutex_lock(&net_lock);
	if (s->type != SOCK_STREAM)
		err = EOPNOTSUPP;
	else if (!s->port)
		err = bind_port(s, 0);
	if (!err) {
		s->listening = 1;
		s->backlog = backlog > 0 ? backlog : 16;
	}
	pthread_mutex_unlock(&net_lock);
	return err ? fail(err) : 0;
}

int __real_connect(int fd, const struct sockaddr *addr, socklen_t len);

int __wrap_connect(int fd, const struct sockaddr *addr, socklen_t len)
{
	struct msock *s = sock_of(fd), *l, *n;
	int err;
	uint16_t port;

	if (!s)
		return __real_connect(fd, addr, len);
	if (is_remote(addr, len))
		return go_real(fd, s) ? -1 : __real_connect(fd, addr, len);
	port = local_port(addr, len, &err);
	if (err)
		return fail(err);
	pthread_mutex_lock(&net_lock);
	if (!s->port && (err = bind_port(s, 0)))
		goto out;
	if (s->type == SOCK_DGRAM) {
		s->peer_port = port;
		s->connected = 1;
		goto out;
	}
	if (s->connected || s->peer) {
		err = EISCONN;
		goto out;
	}
	l = find_bound(SOCK_STREAM, port, 1);
	if (!l || l->npending >= l->backlog) {
		err = ECONNREFUSED;
		goto out;
	}
	n = calloc(1, sizeof(*n));
	if (!n) {
		err = ENOMEM;
		goto out;
	}
	n->type = SOCK_STREAM;
	n->port = port;
	n->peer_port = s->port;
	n->connected = 1;
	n->peer = s;
	s->peer = n;
	s->peer_port = port;
	s->connected = 1;
	/* the newest last, so accept() takes them in order */
	if (!l->pending) {
		l->pending = n;
	} else {
		struct msock *p = l->pending;

		while (p->pending_next)
			p = p->pending_next;
		p->pending_next = n;
	}
	l->npending++;
	changed();
out:
	pthread_mutex_unlock(&net_lock);
	return err ? fail(err) : 0;
}

int __real_accept(int fd, struct sockaddr *addr, socklen_t *len);

int __wrap_accept(int fd, struct sockaddr *addr, socklen_t *len)
{
	struct msock *s = sock_of(fd), *n;
	int nfd;

	if (!s)
		return __real_accept(fd, addr, len);
	pthread_mutex_lock(&net_lock);
	for (;;) {
		if (!s->listening) {
			pthread_mutex_unlock(&net_lock);
			return fail(EINVAL);
		}
		if (s->pending)
			break;
		if (s->nonblock) {
			pthread_mutex_unlock(&net_lock);
			return fail(EWOULDBLOCK);
		}
		wait_change(-1);
	}
	n = s->pending;
	nfd = sock_file(n);
	if (nfd < 0) {
		pthread_mutex_unlock(&net_lock);
		return fail(EMFILE);
	}
	s->pending = n->pending_next;
	n->pending_next = NULL;
	s->npending--;
	fill_addr(addr, len, n->peer_port);
	pthread_mutex_unlock(&net_lock);
	return nfd;
}

/* under net_lock */
static ssize_t stream_send(struct msock *s, const void *p, size_t n, int flags)
{
	size_t room;

	for (;;) {
		if (!s->connected)
			return fail(ENOTCONN);
		if (s->wr_shut || !s->peer)
			return fail(EPIPE);
		room = s->peer->rx.len < STREAM_MAX ?
			       STREAM_MAX - s->peer->rx.len :
			       0;
		if (room || !n)
			break;
		if (s->nonblock || flags & MSG_DONTWAIT)
			return fail(EWOULDBLOCK);
		wait_change(-1);
	}
	if (n > room)
		n = room;
	if (!bytes_add(&s->peer->rx, p, n))
		return fail(ENOBUFS);
	changed();
	return (ssize_t)n;
}

/* under net_lock */
static ssize_t stream_recv(struct msock *s, void *p, size_t n, int flags)
{
	size_t got;

	for (;;) {
		if (s->rx.len) {
			got = bytes_take(&s->rx, p, n, flags & MSG_PEEK);
			if (!(flags & MSG_PEEK))
				changed();
			return (ssize_t)got;
		}
		if (s->eof || s->rd_shut || !n)
			return 0;
		if (!s->connected)
			return fail(ENOTCONN);
		if (s->nonblock || flags & MSG_DONTWAIT)
			return fail(EWOULDBLOCK);
		wait_change(-1);
	}
}

/* under net_lock */
static ssize_t dgram_send(struct msock *s, const void *p, size_t n,
			  uint16_t to)
{
	struct msock *r;
	struct dgram *d;
	int err;

	if (!s->port && (err = bind_port(s, 0)))
		return fail(err);
	r = find_bound(SOCK_DGRAM, to, 0);
	if (!r || r->ndg >= DGRAM_MAX)
		return (ssize_t)n;
	d = malloc(sizeof(*d) + n);
	if (!d)
		return fail(ENOBUFS);
	d->next = NULL;
	d->from = s->port;
	d->len = n;
	memcpy(d->data, p, n);
	if (r->dg_tail)
		r->dg_tail->next = d;
	else
		r->dg_head = d;
	r->dg_tail = d;
	r->ndg++;
	changed();
	return (ssize_t)n;
}

/* under net_lock */
static ssize_t dgram_recv(struct msock *s, void *p, size_t n, int flags,
			  struct sockaddr *from, socklen_t *fromlen)
{
	struct dgram *d;

	while (!s->dg_head) {
		if (s->nonblock || flags & MSG_DONTWAIT)
			return fail(EWOULDBLOCK);
		wait_change(-1);
	}
	d = s->dg_head;
	if (n > d->len)
		n = d->len;
	memcpy(p, d->data, n);
	fill_addr(from, fromlen, d->from);
	if (!(flags & MSG_PEEK)) {
		s->dg_head = d->next;
		if (!s->dg_head)
			s->dg_tail = NULL;
		s->ndg--;
		free(d);
	}
	return (ssize_t)n;
}

ssize_t __real_sendto(int fd, const void *p, size_t n, int flags,
		      const struct sockaddr *to, socklen_t tolen);

ssize_t __wrap_sendto(int fd, const void *p, size_t n, int flags,
		      const struct sockaddr *to, socklen_t tolen)
{
	struct msock *s = sock_of(fd);
	ssize_t r;
	uint16_t port;
	int err = 0;

	if (!s)
		return __real_sendto(fd, p, n, flags, to, tolen);
	if (s->type == SOCK_DGRAM && is_remote(to, tolen))
		return go_real(fd, s) ? -1 :
					__real_sendto(fd, p, n, flags, to, tolen);
	if (s->type == SOCK_DGRAM && to) {
		port = local_port(to, tolen, &err);
		if (err)
			return fail(err);
	}
	pthread_mutex_lock(&net_lock);
	if (s->type == SOCK_STREAM)
		r = stream_send(s, p, n, flags);
	else if (to)
		r = dgram_send(s, p, n, port);
	else if (s->peer_port)
		r = dgram_send(s, p, n, s->peer_port);
	else
		r = fail(EDESTADDRREQ);
	pthread_mutex_unlock(&net_lock);
	return r;
}

ssize_t __real_send(int fd, const void *p, size_t n, int flags);

ssize_t __wrap_send(int fd, const void *p, size_t n, int flags)
{
	if (!sock_of(fd))
		return __real_send(fd, p, n, flags);
	return __wrap_sendto(fd, p, n, flags, NULL, 0);
}

ssize_t __real_recvfrom(int fd, void *p, size_t n, int flags,
			struct sockaddr *from, socklen_t *fromlen);

ssize_t __wrap_recvfrom(int fd, void *p, size_t n, int flags,
			struct sockaddr *from, socklen_t *fromlen)
{
	struct msock *s = sock_of(fd);
	ssize_t r;

	if (!s)
		return __real_recvfrom(fd, p, n, flags, from, fromlen);
	pthread_mutex_lock(&net_lock);
	if (s->type == SOCK_STREAM) {
		r = stream_recv(s, p, n, flags);
		if (r > 0)
			fill_addr(from, fromlen, s->peer_port);
	} else {
		r = dgram_recv(s, p, n, flags, from, fromlen);
	}
	pthread_mutex_unlock(&net_lock);
	return r;
}

ssize_t __real_recv(int fd, void *p, size_t n, int flags);

ssize_t __wrap_recv(int fd, void *p, size_t n, int flags)
{
	if (!sock_of(fd))
		return __real_recv(fd, p, n, flags);
	return __wrap_recvfrom(fd, p, n, flags, NULL, NULL);
}

int __real_shutdown(int fd, int how);

int __wrap_shutdown(int fd, int how)
{
	struct msock *s = sock_of(fd);

	if (!s)
		return __real_shutdown(fd, how);
	pthread_mutex_lock(&net_lock);
	if (how == SHUT_RD || how == SHUT_RDWR)
		s->rd_shut = 1;
	if ((how == SHUT_WR || how == SHUT_RDWR) && !s->wr_shut) {
		s->wr_shut = 1;
		if (s->peer)
			s->peer->eof = 1;
	}
	changed();
	pthread_mutex_unlock(&net_lock);
	return 0;
}

int __real_getsockname(int fd, struct sockaddr *addr, socklen_t *len);

int __wrap_getsockname(int fd, struct sockaddr *addr, socklen_t *len)
{
	struct msock *s = sock_of(fd);

	if (!s)
		return __real_getsockname(fd, addr, len);
	pthread_mutex_lock(&net_lock);
	fill_addr(addr, len, s->port);
	pthread_mutex_unlock(&net_lock);
	return 0;
}

int __real_getpeername(int fd, struct sockaddr *addr, socklen_t *len);

int __wrap_getpeername(int fd, struct sockaddr *addr, socklen_t *len)
{
	struct msock *s = sock_of(fd);
	uint16_t port;

	if (!s)
		return __real_getpeername(fd, addr, len);
	pthread_mutex_lock(&net_lock);
	port = s->connected ? s->peer_port : 0;
	if (port)
		fill_addr(addr, len, port);
	pthread_mutex_unlock(&net_lock);
	return port ? 0 : fail(ENOTCONN);
}

int __real_setsockopt(int fd, int level, int name, const void *value,
		      socklen_t len);

int __wrap_setsockopt(int fd, int level, int name, const void *value,
		      socklen_t len)
{
	if (!sock_of(fd))
		return __real_setsockopt(fd, level, name, value, len);
	return 0;
}

int __real_getsockopt(int fd, int level, int name, void *value,
		      socklen_t *len);

int __wrap_getsockopt(int fd, int level, int name, void *value,
		      socklen_t *len)
{
	struct msock *s = sock_of(fd);
	int v = 0;

	if (!s)
		return __real_getsockopt(fd, level, name, value, len);
	if (level == SOL_SOCKET && name == SO_TYPE)
		v = s->type;
	else if (level == SOL_SOCKET &&
		 (name == SO_RCVBUF || name == SO_SNDBUF))
		v = STREAM_MAX;
	if (value && len && *len >= sizeof(v)) {
		memcpy(value, &v, sizeof(v));
		*len = sizeof(v);
	}
	return 0;
}

int __wrap_fcntl(int fd, int cmd, ...)
{
	struct msock *s = sock_of(fd);
	va_list args;
	int arg;

	va_start(args, cmd);
	arg = va_arg(args, int);
	va_end(args);
	if (!s) {
		/* compat3ds.c's pipes never wait */
		if (compat3ds_pipe_ready(fd, 0) >= 0)
			return cmd == F_GETFL ? O_RDWR | O_NONBLOCK : 0;
		return __real_fcntl(fd, cmd, arg);
	}
	if (cmd == F_GETFL)
		return O_RDWR | (s->nonblock ? O_NONBLOCK : 0);
	if (cmd == F_SETFL)
		s->nonblock = !!(arg & O_NONBLOCK);
	return 0;
}

int __real_ioctl(int fd, int request, ...);

int __wrap_ioctl(int fd, int request, ...)
{
	struct msock *s = sock_of(fd);
	va_list args;
	int *arg;

	va_start(args, request);
	arg = va_arg(args, int *);
	va_end(args);
	if (!s) {
		if (compat3ds_pipe_ready(fd, 0) >= 0)
			return 0;
		return __real_ioctl(fd, request, arg);
	}
	if ((unsigned int)request == (unsigned int)FIONBIO && arg) {
		s->nonblock = !!*arg;
	} else if ((unsigned int)request == (unsigned int)FIONREAD && arg) {
		pthread_mutex_lock(&net_lock);
		*arg = s->type == SOCK_STREAM ? (int)s->rx.len :
		       s->dg_head	      ? (int)s->dg_head->len :
						0;
		pthread_mutex_unlock(&net_lock);
	}
	return 0;
}

/* under net_lock: 1 when fd is ready, 0 when not, -1 when not ours */
static int ready(int fd, int for_write)
{
	struct msock *s = sock_of(fd);

	if (!s)
		return compat3ds_pipe_ready(fd, for_write);
	if (s->listening)
		return !for_write && s->pending;
	if (s->type == SOCK_DGRAM)
		return for_write || s->dg_head;
	if (for_write)
		return s->connected &&
		       (!s->peer || s->wr_shut || s->peer->rx.len < STREAM_MAX);
	return s->rx.len || s->eof || s->rd_shut;
}

int __real_select(int nfds, fd_set *rd, fd_set *wr, fd_set *ex,
		  struct timeval *timeout);

/*
 * A select() with our files checks them itself. With the service's sockets
 * too, it asks the service about those without waiting, then waits a little
 * and asks again: all the program's socket calls share one session with the
 * service, so a call waiting there would hold up the other threads' calls.
 */
int __wrap_select(int nfds, fd_set *rd, fd_set *wr, fd_set *ex,
		  struct timeval *timeout)
{
	fd_set our_rd, our_wr, real_rd, real_wr, real_ex;
	int fd, ours = 0, real_nfds = 0, n;
	long long until = -1;

	if (nfds > FD_SETSIZE)
		nfds = FD_SETSIZE;
	FD_ZERO(&our_rd);
	FD_ZERO(&our_wr);
	FD_ZERO(&real_rd);
	FD_ZERO(&real_wr);
	FD_ZERO(&real_ex);
	for (fd = 0; fd < nfds; fd++) {
		int r = rd && FD_ISSET(fd, rd);
		int w = wr && FD_ISSET(fd, wr);
		int x = ex && FD_ISSET(fd, ex);

		if (!(r || w || x))
			continue;
		if (is_ours(fd)) {
			if (r)
				FD_SET(fd, &our_rd);
			if (w)
				FD_SET(fd, &our_wr);
			ours = 1;
			continue;
		}
		if (r)
			FD_SET(fd, &real_rd);
		if (w)
			FD_SET(fd, &real_wr);
		if (x)
			FD_SET(fd, &real_ex);
		real_nfds = fd + 1;
	}
	if (!ours)
		return __real_select(nfds, rd, wr, ex, timeout);

	if (timeout)
		until = now_us() + (long long)timeout->tv_sec * 1000000 +
			timeout->tv_usec;
	pthread_mutex_lock(&net_lock);
	for (;;) {
		fd_set out_rd, out_wr, out_ex;

		n = 0;
		FD_ZERO(&out_rd);
		FD_ZERO(&out_wr);
		FD_ZERO(&out_ex);
		for (fd = 0; fd < nfds; fd++) {
			if (FD_ISSET(fd, &our_rd) && ready(fd, 0) > 0) {
				FD_SET(fd, &out_rd);
				n++;
			}
			if (FD_ISSET(fd, &our_wr) && ready(fd, 1) > 0) {
				FD_SET(fd, &out_wr);
				n++;
			}
		}
		if (real_nfds) {
			fd_set r = real_rd, w = real_wr, x = real_ex;
			struct timeval none = { 0, 0 };
			int s;

			pthread_mutex_unlock(&net_lock);
			s = __real_select(real_nfds, &r, &w, &x, &none);
			pthread_mutex_lock(&net_lock);
			if (s < 0) {
				pthread_mutex_unlock(&net_lock);
				return -1;
			}
			for (fd = 0; s > 0 && fd < real_nfds; fd++) {
				if (FD_ISSET(fd, &r))
					FD_SET(fd, &out_rd);
				if (FD_ISSET(fd, &w))
					FD_SET(fd, &out_wr);
				if (FD_ISSET(fd, &x))
					FD_SET(fd, &out_ex);
			}
			if (s > 0)
				n += s;
		}
		if (n || (until >= 0 && now_us() >= until)) {
			pthread_mutex_unlock(&net_lock);
			if (rd)
				*rd = out_rd;
			if (wr)
				*wr = out_wr;
			if (ex)
				*ex = out_ex;
			return n;
		}
		wait_change(real_nfds ? 2000 :
			    until >= 0 ? until - now_us() : -1);
	}
}

int __real_poll(struct pollfd *fds, nfds_t count, int timeout);

/* As select() above. */
int __wrap_poll(struct pollfd *fds, nfds_t count, int timeout)
{
	struct pollfd *real;
	nfds_t i, nreal = 0;
	int n, ours = 0;
	long long until = timeout < 0 ? -1 : now_us() + timeout * 1000LL;

	for (i = 0; i < count; i++)
		if (is_ours(fds[i].fd))
			ours = 1;
		else
			nreal++;
	if (!ours)
		return __real_poll(fds, count, timeout);
	real = nreal ? calloc(nreal, sizeof(*real)) : NULL;
	if (nreal && !real)
		return fail(ENOMEM);

	pthread_mutex_lock(&net_lock);
	for (;;) {
		nfds_t at = 0;

		n = 0;
		for (i = 0; i < count; i++) {
			fds[i].revents = 0;
			if (!is_ours(fds[i].fd)) {
				real[at] = fds[i];
				real[at++].revents = 0;
				continue;
			}
			if (fds[i].events & POLLIN && ready(fds[i].fd, 0) > 0)
				fds[i].revents |= POLLIN;
			if (fds[i].events & POLLOUT && ready(fds[i].fd, 1) > 0)
				fds[i].revents |= POLLOUT;
			if (fds[i].revents)
				n++;
		}
		if (nreal) {
			int s;

			pthread_mutex_unlock(&net_lock);
			s = __real_poll(real, nreal, 0);
			pthread_mutex_lock(&net_lock);
			if (s < 0) {
				pthread_mutex_unlock(&net_lock);
				free(real);
				return -1;
			}
			for (i = 0, at = 0; i < count; i++) {
				if (is_ours(fds[i].fd))
					continue;
				fds[i].revents = real[at++].revents;
				if (fds[i].revents)
					n++;
			}
		}
		if (n || (until >= 0 && now_us() >= until))
			break;
		wait_change(nreal ? 2000 : until >= 0 ? until - now_us() : -1);
	}
	pthread_mutex_unlock(&net_lock);
	free(real);
	return n;
}
