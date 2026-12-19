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

// ZMQDealerWrapper and ZMQRouterWrapper for the 3DS build, where every
// server runs in one process. They keep the queues the servers use
// (incomingQueue_, outgoingQueue_), but a message enqueued to send goes
// straight into its receiver's incoming queue: no socket and no thread.
//
// The queues live on a process-wide bus, made on first use by either side,
// so a message sent before its receiver exists waits for it.

#pragma once

#include "common/ipp.h"

// IPPMessage comes from common/zmq_router_wrapper.h, the only includer.

#include <concurrentqueue.h>

#include <cstring>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <utility>
#include <vector>

namespace inproc
{

class Bus final
{
public:
    static auto get() -> Bus&
    {
        static Bus bus;
        return bus;
    }

    // What the router at endpoint receives.
    auto routerQueue(const std::string& endpoint) -> moodycamel::ConcurrentQueue<IPPMessage>&
    {
        const std::lock_guard lock(mutex_);
        auto&                 slot = routers_[endpoint];
        if (!slot)
        {
            slot = std::make_unique<moodycamel::ConcurrentQueue<IPPMessage>>();
        }
        return *slot;
    }

    // What the dealer with routingId receives.
    auto dealerQueue(const uint64 routingId) -> moodycamel::ConcurrentQueue<zmq::message_t>&
    {
        const std::lock_guard lock(mutex_);
        auto&                 slot = dealers_[routingId];
        if (!slot)
        {
            slot = std::make_unique<moodycamel::ConcurrentQueue<zmq::message_t>>();
        }
        return *slot;
    }

private:
    std::mutex                                                                         mutex_;
    std::map<std::string, std::unique_ptr<moodycamel::ConcurrentQueue<IPPMessage>>>    routers_;
    std::map<uint64, std::unique_ptr<moodycamel::ConcurrentQueue<zmq::message_t>>>     dealers_;
};

// A dealer's outgoing queue: each message goes to the router, tagged with
// the dealer's routing ID as ZeroMQ's router socket would tag it.
class DealerOutgoing final
{
public:
    DealerOutgoing(const std::string& endpoint, const uint64 routingId)
    : router_(Bus::get().routerQueue(endpoint))
    , routingId_(routingId)
    {
    }

    auto enqueue(zmq::message_t&& message) -> bool
    {
        const auto* bytes = message.data<uint8>();
        return router_.enqueue(IPPMessage{ IPP(routingId_), std::vector<uint8>(bytes, bytes + message.size()) });
    }

private:
    moodycamel::ConcurrentQueue<IPPMessage>& router_;
    uint64                                   routingId_;
};

// A router's outgoing queue: each message goes to the dealer it names.
class RouterOutgoing final
{
public:
    auto enqueue(const IPPMessage& message) -> bool
    {
        return Bus::get().dealerQueue(message.ipp.getRawIPP()).enqueue(zmq::message_t(message.payload));
    }
};

} // namespace inproc

class ZMQDealerWrapper final
{
public:
    ZMQDealerWrapper(const std::string& endpoint, const uint64 routingId)
    : incomingQueue_(inproc::Bus::get().dealerQueue(routingId))
    , outgoingQueue_(endpoint, routingId)
    {
    }

    moodycamel::ConcurrentQueue<zmq::message_t>& incomingQueue_;
    inproc::DealerOutgoing                       outgoingQueue_;
};

class ZMQRouterWrapper final
{
public:
    explicit ZMQRouterWrapper(const std::string& endpoint)
    : incomingQueue_(inproc::Bus::get().routerQueue(endpoint))
    {
    }

    moodycamel::ConcurrentQueue<IPPMessage>& incomingQueue_;
    inproc::RouterOutgoing                   outgoingQueue_;
};
