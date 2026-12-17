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

// ZMQService for the 3DS build, where every server runs in one process.
// It has the same interface as the ZeroMQ one, but a message sent on a
// channel goes straight into its receiver's incoming queue: no socket and
// no I/O thread.
//
// The queues are made on first use by either side, so a message sent
// before its receiver registers waits for it.

#pragma once

#include <common/cbasetypes.h>
#include <common/ipp_message.h>
#include <common/zmq/channel.h>

#include <map>
#include <memory>
#include <mutex>
#include <string>

#include <concurrentqueue.h>
#include <zmq.hpp>

class ZMQService final
{
public:
    explicit ZMQService(std::string threadName = "ZMQ I/O");
    ~ZMQService() = default;

    ZMQService(const ZMQService&)                    = delete;
    auto operator=(const ZMQService&) -> ZMQService& = delete;
    ZMQService(ZMQService&&)                         = delete;
    auto operator=(ZMQService&&) -> ZMQService&      = delete;

    [[nodiscard]] auto registerRouter(const std::string& endpoint) -> ipc::Channel<IPPMessage>;

    [[nodiscard]] auto registerDealer(const std::string& endpoint, uint64 routingId) -> ipc::Channel<zmq::message_t>;

    auto stop() noexcept -> void
    {
    }

private:
    struct RouterQueues
    {
        moodycamel::ConcurrentQueue<IPPMessage> incoming;
        moodycamel::ConcurrentQueue<IPPMessage> outgoing;
    };

    struct DealerQueues
    {
        moodycamel::ConcurrentQueue<zmq::message_t> incoming;
        moodycamel::ConcurrentQueue<zmq::message_t> outgoing;
    };

    auto routerQueues(const std::string& endpoint) -> RouterQueues&;
    auto dealerQueues(uint64 routingId) -> DealerQueues&;

    // Move what a router or dealer has queued to send into its receivers.
    auto pumpRouter(RouterQueues& router) -> void;
    auto pumpDealer(DealerQueues& dealer, const std::string& endpoint, uint64 routingId) -> void;

    // Static: each server in the process has its own Application and its
    // own ZMQService, but they all talk over one bus.
    static inline std::mutex                                          mutex_;
    static inline std::map<std::string, std::unique_ptr<RouterQueues>> routers_;
    static inline std::map<uint64, std::unique_ptr<DealerQueues>>      dealers_;
};
