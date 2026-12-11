// libctru's sockets have send/recv but no scatter-gather. asio asks for
// sendmsg/recvmsg with an iovec list; these gather into one buffer and use
// sendto/recvfrom.
#pragma once

#include <errno.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <unistd.h>

#ifndef IOV_MAX
#define IOV_MAX 64
#endif

#ifndef MSG_TRUNC
#define MSG_TRUNC 0x0020
#endif

#ifndef MSG_EOR
#define MSG_EOR 0x0080
#endif

#ifdef __cplusplus
extern "C" {
#endif

struct iovec
{
    void*  iov_base;
    size_t iov_len;
};

struct msghdr
{
    void*         msg_name;
    socklen_t     msg_namelen;
    struct iovec* msg_iov;
    int           msg_iovlen;
    void*         msg_control;
    socklen_t     msg_controllen;
    int           msg_flags;
};

static inline size_t compat_iov_total(const struct iovec* iov, int count)
{
    size_t total = 0;
    for (int i = 0; i < count; ++i)
        total += iov[i].iov_len;
    return total;
}

static inline ssize_t sendmsg(int fd, const struct msghdr* msg, int flags)
{
    if (msg->msg_iovlen == 1)
        return sendto(fd, msg->msg_iov[0].iov_base, msg->msg_iov[0].iov_len, flags,
                      (const struct sockaddr*)msg->msg_name, msg->msg_namelen);

    const size_t total = compat_iov_total(msg->msg_iov, msg->msg_iovlen);
    char*        buf   = (char*)malloc(total ? total : 1);
    if (!buf)
    {
        errno = ENOMEM;
        return -1;
    }
    size_t at = 0;
    for (int i = 0; i < msg->msg_iovlen; ++i)
    {
        memcpy(buf + at, msg->msg_iov[i].iov_base, msg->msg_iov[i].iov_len);
        at += msg->msg_iov[i].iov_len;
    }
    const ssize_t n = sendto(fd, buf, total, flags, (const struct sockaddr*)msg->msg_name, msg->msg_namelen);
    free(buf);
    return n;
}

static inline ssize_t recvmsg(int fd, struct msghdr* msg, int flags)
{
    msg->msg_flags      = 0;
    msg->msg_controllen = 0;
    if (msg->msg_iovlen == 1)
        return recvfrom(fd, msg->msg_iov[0].iov_base, msg->msg_iov[0].iov_len, flags,
                        (struct sockaddr*)msg->msg_name, msg->msg_name ? &msg->msg_namelen : NULL);

    const size_t total = compat_iov_total(msg->msg_iov, msg->msg_iovlen);
    char*        buf   = (char*)malloc(total ? total : 1);
    if (!buf)
    {
        errno = ENOMEM;
        return -1;
    }
    const ssize_t n = recvfrom(fd, buf, total, flags, (struct sockaddr*)msg->msg_name,
                               msg->msg_name ? &msg->msg_namelen : NULL);
    size_t at = 0;
    for (int i = 0; n > 0 && i < msg->msg_iovlen && at < (size_t)n; ++i)
    {
        size_t part = msg->msg_iov[i].iov_len;
        if (part > (size_t)n - at)
            part = (size_t)n - at;
        memcpy(msg->msg_iov[i].iov_base, buf + at, part);
        at += part;
    }
    free(buf);
    return n;
}

static inline ssize_t writev(int fd, const struct iovec* iov, int count)
{
    struct msghdr msg = { NULL, 0, (struct iovec*)iov, count, NULL, 0, 0 };
    return sendmsg(fd, &msg, 0);
}

static inline ssize_t readv(int fd, const struct iovec* iov, int count)
{
    struct msghdr msg = { NULL, 0, (struct iovec*)iov, count, NULL, 0, 0 };
    return recvmsg(fd, &msg, 0);
}

#ifdef __cplusplus
}
#endif
