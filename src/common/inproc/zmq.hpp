/*
===========================================================================

  Copyright (c) 2026 LandSandBoat Dev Teams

  This program is free software: you can redistribute it and/or modify
  it under the terms of the GNU General Public License as published by
  the Free Software Foundation, either version 3 of the License, or
  (at your option) any later version.

  This program is distributed in the hope that it will be useful,
  but WITHOUT ANY WARRANTY; without even the implied warranty of
  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
  GNU General Public License for more details.

  You should have received a copy of the GNU General Public License
  along with this program.  If not, see http://www.gnu.org/licenses/

===========================================================================
*/

// The 3DS build runs every server in one process and has no ZeroMQ. This
// header stands in for cppzmq with the one type the servers keep using,
// message_t: a buffer of bytes. common/inproc_bus.h moves the messages.

#pragma once

#include <cstddef>
#include <cstdint>
#include <cstring>
#include <iterator>
#include <vector>

namespace zmq
{

class message_t
{
public:
    message_t() = default;

    message_t(const void* data, std::size_t size)
    : bytes_(static_cast<const uint8_t*>(data), static_cast<const uint8_t*>(data) + size)
    {
    }

    template <typename Range>
    explicit message_t(const Range& range)
    : bytes_(reinterpret_cast<const uint8_t*>(std::data(range)),
             reinterpret_cast<const uint8_t*>(std::data(range)) + std::size(range) * sizeof(*std::data(range)))
    {
    }

    message_t(message_t&&) noexcept            = default;
    message_t& operator=(message_t&&) noexcept = default;
    message_t(const message_t&)                = delete;
    message_t& operator=(const message_t&)     = delete;

    auto data() -> void*
    {
        return bytes_.data();
    }

    auto data() const -> const void*
    {
        return bytes_.data();
    }

    template <typename T>
    auto data() -> T*
    {
        return reinterpret_cast<T*>(bytes_.data());
    }

    template <typename T>
    auto data() const -> const T*
    {
        return reinterpret_cast<const T*>(bytes_.data());
    }

    auto size() const -> std::size_t
    {
        return bytes_.size();
    }

private:
    std::vector<uint8_t> bytes_;
};

} // namespace zmq
