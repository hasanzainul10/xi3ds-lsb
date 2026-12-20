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
#include <string>

// memnet.c's way out to the real network; a PC test has no memnet.
extern "C" int xi3ds_real_socket(int domain, int type, int protocol) __attribute__((weak));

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

// The body of the reply; Error with its status when that is not 200.
auto postTo(const std::string& address, int port, const std::string& keyHeader, const Bytes& body, int timeoutMs) -> Bytes
{
    const auto end = Clock::now() + std::chrono::milliseconds(timeoutMs);
    Socket     s;
    s.fd = connectTo(address, port, end);

    const std::string head = "POST /xifo HTTP/1.1\r\nHost: " + address + ":" + std::to_string(port) + "\r\nX-Coop-Key: " + keyHeader +
                             "\r\nContent-Type: application/octet-stream\r\nContent-Length: " + std::to_string(body.size()) +
                             "\r\nConnection: close\r\n\r\n";
    sendAll(s.fd, address, (const uint8_t*)head.data(), head.size(), end);
    sendAll(s.fd, address, body.data(), body.size(), end);

    Bytes  got;
    size_t bodyAt = 0, length = (size_t)-1;
    int    status = 0;
    for (;;)
    {
        if (bodyAt && length != (size_t)-1 && got.size() >= bodyAt + length)
        {
            break;
        }
        uint8_t       buf[4096];
        const ssize_t n = ::recv(s.fd, buf, sizeof(buf), 0);
        if (n > 0)
        {
            got.insert(got.end(), buf, buf + n);
            if (got.size() > MAX_REPLY)
            {
                throw Error("Your friend's world sent too much.", "unreachable");
            }
        }
        else if (n == 0)
        {
            break;
        }
        else if (errno == EWOULDBLOCK || errno == EAGAIN || errno == EINTR)
        {
            if (!wait(s.fd, POLLIN, end))
            {
                throw unreachable(address, "timed out");
            }
            continue;
        }
        else
        {
            throw unreachable(address, "the connection broke");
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
        throw unreachable(address, "no reply");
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
        raw = postTo(where.address, where.port, keyHeader, seal(key, obj, blob), timeoutMs);
    }
    catch (const Error& e)
    {
        if (e.code == "403")
        {
            throw Error("Your friend's launcher did not accept the invite code (or does not know this visit).", "key");
        }
        if (e.code != "unreachable")
        {
            throw unreachable(where.address, e.what());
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
    return call(invite, "invite", inviteKey(invite), { { "op", "hello" } }, {}, timeoutMs);
}

} // namespace coop
