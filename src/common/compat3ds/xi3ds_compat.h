// Force-included in every file of the XI_3DS build. libctru's sockets are
// IPv4 only and lack some POSIX names that asio and the servers spell out.
// The servers use none of these at run time on the 3DS (no IPv6, no
// multicast, no resource limits): they only need to compile. Values follow
// BSD where libctru follows it.
#pragma once

#include <errno.h>
#include <netdb.h>
#include <netinet/in.h>
#include <stdint.h>
#include <sys/socket.h>

#ifndef ESHUTDOWN
#define ESHUTDOWN 108
#endif

#ifndef EAI_AGAIN
#define EAI_AGAIN (-310)
#endif
#ifndef EAI_BADFLAGS
#define EAI_BADFLAGS (-311)
#endif
#ifndef EAI_FAIL
#define EAI_FAIL (-312)
#endif
#ifndef EAI_SERVICE
#define EAI_SERVICE (-313)
#endif

#ifndef FIONREAD
#define FIONREAD 0x4004667F
#endif

#ifndef SOCK_RAW
#define SOCK_RAW 3
#endif
#ifndef SOCK_SEQPACKET
#define SOCK_SEQPACKET 5
#endif
#ifndef SOMAXCONN
#define SOMAXCONN 8
#endif
#ifndef SO_DEBUG
#define SO_DEBUG 0x0001
#endif
#ifndef SO_KEEPALIVE
#define SO_KEEPALIVE 0x0008
#endif
#ifndef SO_DONTROUTE
#define SO_DONTROUTE 0x0010
#endif

#ifndef IPPROTO_ICMP
#define IPPROTO_ICMP 1
#endif
#ifndef IPPROTO_IPV6
#define IPPROTO_IPV6 41
#endif
#ifndef IPPROTO_ICMPV6
#define IPPROTO_ICMPV6 58
#endif
#ifndef IP_MULTICAST_IF
#define IP_MULTICAST_IF 32
#endif
#ifndef IPV6_UNICAST_HOPS
#define IPV6_UNICAST_HOPS 16
#define IPV6_MULTICAST_IF 17
#define IPV6_MULTICAST_HOPS 18
#define IPV6_MULTICAST_LOOP 19
#define IPV6_JOIN_GROUP 20
#define IPV6_LEAVE_GROUP 21
#endif

#ifndef SA_RESTART
#define SA_RESTART 0
#endif
#ifndef SA_NOCLDWAIT
#define SA_NOCLDWAIT 0
#endif

#ifdef __cplusplus
extern "C" {
#endif

struct in6_addr
{
    uint8_t s6_addr[16];
};

struct sockaddr_in6
{
    sa_family_t     sin6_family;
    in_port_t       sin6_port;
    uint32_t        sin6_flowinfo;
    struct in6_addr sin6_addr;
    uint32_t        sin6_scope_id;
};

struct ipv6_mreq
{
    struct in6_addr ipv6mr_multiaddr;
    unsigned int    ipv6mr_interface;
};

#define RLIMIT_NOFILE 7

typedef unsigned long rlim_t;

struct rlimit
{
    rlim_t rlim_cur;
    rlim_t rlim_max;
};

static inline int getrlimit(int resource, struct rlimit* limit)
{
    (void)resource;
    (void)limit;
    errno = ENOSYS;
    return -1;
}

static inline int setrlimit(int resource, const struct rlimit* limit)
{
    (void)resource;
    (void)limit;
    errno = ENOSYS;
    return -1;
}

#ifdef __cplusplus
}
#endif
