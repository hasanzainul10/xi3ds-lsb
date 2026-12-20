/*
===========================================================================

  Copyright (c) 2026 LandSandBoat Dev Teams

  This program is free software: you can redistribute it and/or modify
  it under the terms of the GNU General Public License as published by
  the Free Software Foundation, either version 3 of the License, or
  (at your option) any later version.

  This program is distributed in the hope that it will be useful,
  but WITHOUT ANY WARRANTY; without even the implied warranty of
  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
  GNU General Public License for more details.

  You should have received a copy of the GNU General Public License
  along with this program.  If not, see http://www.gnu.org/licenses/

===========================================================================
*/

#include "coop_net.h"

#include <arpa/inet.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>

#include <algorithm>
#include <cctype>
#include <cerrno>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <string>

// memnet.c's way out to the real network; a PC test has no memnet.
extern "C" int xi3ds_real_socket(int domain, int type, int protocol) __attribute__((weak));

// The viewer's pinned TLS (xinet_sock.c), for open worlds. Without the
// viewer they are missing, and open worlds cannot be reached.
extern "C" void* xi_tls_dial(const char* host, uint16_t port, const char* pin, int wait_ms, char* err, size_t errn) __attribute__((weak));
extern "C" int   xi_tls_write(void* conn, const void* p, size_t n) __attribute__((weak));
extern "C" long  xi_tls_read(void* conn, void* p, size_t n, int wait_ms) __attribute__((weak));
extern "C" void  xi_tls_hangup(void* conn) __attribute__((weak));

namespace coop
{

namespace
{

// launcher_coop.MAX_BODY, and room for the headers.
constexpr size_t MAX_REPLY = 48 * 1024 * 1024 + 1024;

using Clock = std::chrono::steady_clock;

struct Socket
{
    int fd = -1;

    ~Socket()
    {
        if (fd >= 0)
        {
            ::close(fd);
        }
    }
};

auto msLeft(Clock::time_point end) -> int
{
    const auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(end - Clock::now()).count();
    return ms > 0 ? (int)ms : 0;
}

// Waits for the socket; false when the time is up.
auto wait(int fd, short events, Clock::time_point end) -> bool
{
    for (;;)
    {
        pollfd    p{ fd, events, 0 };
        const int left = msLeft(end);
        const int got  = ::poll(&p, 1, left);
        if (got > 0)
        {
            return true;
        }
        if (got == 0 || left == 0)
        {
            return false;
        }
        if (errno != EINTR)
        {
            return true;
        }
    }
}

auto unreachable(const std::string& address, const char* how) -> Error
{
    return Error("Your friend's world at " + address + " did not answer (" + how +
                     "). Is hosting on there, and is this 3DS on the same network (or both in Tailscale)?",
                 "unreachable");
}

auto unreachableOpen(const std::string& address, const char* how) -> Error
{
    return Error("The world at " + address + " did not answer (" + how + "). Is this 3DS online?", "unreachable");
}

auto connectTo(const std::string& address, int port, Clock::time_point end) -> int
{
    addrinfo hints{};
    hints.ai_family   = AF_INET;
    hints.ai_socktype = SOCK_STREAM;
    addrinfo* found   = nullptr;
    if (::getaddrinfo(address.c_str(), std::to_string(port).c_str(), &hints, &found) != 0 || !found)
    {
        throw unreachable(address, "its name was not found");
    }
    sockaddr_in to{};
    std::memcpy(&to, found->ai_addr, sizeof(to));
    ::freeaddrinfo(found);

    Socket s;
    s.fd = xi3ds_real_socket ? xi3ds_real_socket(AF_INET, SOCK_STREAM, 0) : ::socket(AF_INET, SOCK_STREAM, 0);
    if (s.fd < 0)
    {
        throw unreachable(address, "no network");
    }
    const int flags = ::fcntl(s.fd, F_GETFL, 0);
    ::fcntl(s.fd, F_SETFL, flags | O_NONBLOCK);
    if (::connect(s.fd, (const sockaddr*)&to, sizeof(to)) < 0)
    {
        if (errno != EINPROGRESS && errno != EWOULDBLOCK && errno != EALREADY)
        {
            throw unreachable(address, errno == ECONNREFUSED ? "refused" : "no route");
        }
        if (!wait(s.fd, POLLOUT, end))
        {
            throw unreachable(address, "timed out");
        }
        int       err = 0;
        socklen_t len = sizeof(err);
        if (::getsockopt(s.fd, SOL_SOCKET, SO_ERROR, &err, &len) == 0 && err)
        {
            throw unreachable(address, err == ECONNREFUSED ? "refused" : "no route");
        }
    }
    const int fd = s.fd;
    s.fd         = -1;
    return fd;
}

void sendAll(int fd, const std::string& address, const uint8_t* p, size_t n, Clock::time_point end)
{
    while (n)
    {
        const ssize_t sent = ::send(fd, p, n, 0);
        if (sent > 0)
        {
            p += sent;
            n -= (size_t)sent;
            continue;
        }
        if (sent < 0 && (errno == EWOULDBLOCK || errno == EAGAIN || errno == EINTR))
        {
            if (!wait(fd, POLLOUT, end))
            {
                throw unreachable(address, "timed out");
            }
            continue;
        }
        throw unreachable(address, "the connection broke");
    }
}

// One connection to a world: plain TCP, or TLS for an open world.
class Link
{
public:
    virtual ~Link() = default;

    virtual void put(const uint8_t* p, size_t n) = 0;
    // Bytes read, or 0 when the world closed the connection.
    virtual auto get(uint8_t* p, size_t n) -> size_t = 0;
};

class PlainLink : public Link
{
public:
    PlainLink(const std::string& address, int port, Clock::time_point end)
    : address_(address)
    , end_(end)
    {
        s_.fd = connectTo(address, port, end);
    }

    void put(const uint8_t* p, size_t n) override
    {
        sendAll(s_.fd, address_, p, n, end_);
    }

    auto get(uint8_t* p, size_t n) -> size_t override
    {
        for (;;)
        {
            const ssize_t got = ::recv(s_.fd, p, n, 0);
            if (got >= 0)
            {
                return (size_t)got;
            }
            if (errno != EWOULDBLOCK && errno != EAGAIN && errno != EINTR)
            {
                throw unreachable(address_, "the connection broke");
            }
            if (!wait(s_.fd, POLLIN, end_))
            {
                throw unreachable(address_, "timed out");
            }
        }
    }

private:
    std::string       address_;
    Clock::time_point end_;
    Socket            s_;
};

class TlsLink : public Link
{
public:
    TlsLink(const std::string& address, int port, const std::string& pin, Clock::time_point end)
    : address_(address)
    , end_(end)
    {
        if (!xi_tls_dial || !xi_tls_write || !xi_tls_read || !xi_tls_hangup)
        {
            throw unreachableOpen(address, "no secure connections in this build");
        }
        char err[128] = "";
        conn_         = xi_tls_dial(address.c_str(), (uint16_t)port, pin.c_str(), std::max(msLeft(end), 1), err, sizeof(err));
        if (!conn_ && std::strcmp(err, "pin") == 0)
        {
            throw Error("That world's server key is not the one in its link, so nothing was sent. Ask for the world's link again.", "pin");
        }
        if (!conn_)
        {
            throw unreachableOpen(address, err[0] ? err : "no route");
        }
    }

    ~TlsLink() override
    {
        xi_tls_hangup(conn_);
    }

    void put(const uint8_t* p, size_t n) override
    {
        if (!xi_tls_write(conn_, p, n))
        {
            throw unreachableOpen(address_, "the connection broke");
        }
    }

    auto get(uint8_t* p, size_t n) -> size_t override
    {
        for (;;)
        {
            const long got = xi_tls_read(conn_, p, n, std::min(msLeft(end_), 500));
            if (got != 0)
            {
                return got > 0 ? (size_t)got : 0;
            }
            if (msLeft(end_) == 0)
            {
                throw unreachableOpen(address_, "timed out");
            }
        }
    }

private:
    std::string       address_;
    Clock::time_point end_;
    void*             conn_ = nullptr;
};

// The body of the reply; Error with its status when that is not 200.
auto postTo(const Invite& where, const std::string& keyHeader, const Bytes& body, int timeoutMs) -> Bytes
{
    const auto&           address = where.address;
    const int             port    = where.port;
    const auto            end     = Clock::now() + std::chrono::milliseconds(timeoutMs);
    std::unique_ptr<Link> link;
    if (where.pin.empty())
    {
        link = std::make_unique<PlainLink>(address, port, end);
    }
    else
    {
        link = std::make_unique<TlsLink>(address, port, where.pin, end);
    }

    const std::string head = "POST /xifo HTTP/1.1\r\nHost: " + address + ":" + std::to_string(port) + "\r\nX-Coop-Key: " + keyHeader +
                             "\r\nContent-Type: application/octet-stream\r\nContent-Length: " + std::to_string(body.size()) +
                             "\r\nConnection: close\r\n\r\n";
    link->put((const uint8_t*)head.data(), head.size());
    link->put(body.data(), body.size());

    Bytes  got;
    size_t bodyAt = 0, length = (size_t)-1;
    int    status = 0;
    for (;;)
    {
        if (bodyAt && length != (size_t)-1 && got.size() >= bodyAt + length)
        {
            break;
        }
        uint8_t      buf[4096];
        const size_t n = link->get(buf, sizeof(buf));
        if (n == 0)
        {
            break;
        }
        got.insert(got.end(), buf, buf + n);
        if (got.size() > MAX_REPLY)
        {
            throw Error("Your friend's world sent too much.", "unreachable");
        }
        if (!bodyAt)
        {
            const std::string text(got.begin(), got.end());
            const auto        split = text.find("\r\n\r\n");
            if (split == std::string::npos)
            {
                continue;
            }
            bodyAt = split + 4;
            std::sscanf(text.c_str(), "HTTP/%*s %d", &status);
            std::string lower = text.substr(0, split);
            for (auto& ch : lower)
            {
                ch = (char)std::tolower((unsigned char)ch);
            }
            const auto at = lower.find("\r\ncontent-length:");
            if (at != std::string::npos)
            {
                length = std::strtoul(lower.c_str() + at + 17, nullptr, 10);
            }
        }
    }
    if (!bodyAt)
    {
        throw where.open ? unreachableOpen(address, "no reply") : unreachable(address, "no reply");
    }
    if (status != 200)
    {
        throw Error("HTTP " + std::to_string(status), std::to_string(status));
    }
    const size_t stop = length == (size_t)-1 ? got.size() : std::min(got.size(), bodyAt + length);
    return Bytes(got.begin() + bodyAt, got.begin() + stop);
}

} // namespace

auto call(const Invite& where, const std::string& keyHeader, const Bytes& key, const nlohmann::json& obj, const Bytes& blob, int timeoutMs, Bytes* replyBlob) -> nlohmann::json
{
    Bytes raw;
    try
    {
        raw = postTo(where, keyHeader, seal(key, obj, blob), timeoutMs);
    }
    catch (const Error& e)
    {
        if (e.code == "403")
        {
            throw Error("Your friend's launcher did not accept the invite code (or does not know this visit).", "key");
        }
        if (e.code != "unreachable" && e.code != "pin")
        {
            throw where.open ? unreachableOpen(where.address, e.what()) : unreachable(where.address, e.what());
        }
        throw;
    }
    const auto reply = unseal(key, raw, replyBlob);
    if (!reply.value("ok", false))
    {
        const auto error = reply.contains("error") && reply["error"].is_string() ? reply["error"].get<std::string>() : "";
        const auto code  = reply.contains("code") && reply["code"].is_string() ? reply["code"].get<std::string>() : "";
        throw Error(error.empty() ? "Your friend's launcher said no." : error, code);
    }
    return reply;
}

auto hello(const Invite& invite, int timeoutMs) -> nlohmann::json
{
    if (invite.open)
    {
        auto reply = call(invite, "open", inviteKey(invite), { { "op", "hello" } }, {}, timeoutMs);
        if (!reply.value("open_world", false))
        {
            throw Error("That world is for invited friends only.", "closed");
        }
        return reply;
    }
    return call(invite, "invite", inviteKey(invite), { { "op", "hello" } }, {}, timeoutMs);
}

} // namespace coop
