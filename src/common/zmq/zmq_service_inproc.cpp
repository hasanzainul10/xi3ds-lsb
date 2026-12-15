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

#include <common/zmq/zmq_service_inproc.h>

#include <common/ipp.h>

#include <utility>
#include <vector>

ZMQService::ZMQService(std::string)
{
}

auto ZMQService::routerQueues(const std::string& endpoint) -> RouterQueues&
{
    const std::lock_guard lock(mutex_);
    auto&                 slot = routers_[endpoint];
    if (!slot)
    {
        slot = std::make_unique<RouterQueues>();
    }
    return *slot;
}

auto ZMQService::dealerQueues(const uint64 routingId) -> DealerQueues&
{
    const std::lock_guard lock(mutex_);
    auto&                 slot = dealers_[routingId];
    if (!slot)
    {
        slot = std::make_unique<DealerQueues>();
    }
    return *slot;
}

auto ZMQService::registerRouter(const std::string& endpoint) -> ipc::Channel<IPPMessage>
{
    auto& queues = routerQueues(endpoint);

    return ipc::Channel<IPPMessage>{ queues.incoming,
                                     queues.outgoing,
                                     [this, &queues]()
                                     {
                                         pumpRouter(queues);
                                     } };
}

auto ZMQService::registerDealer(const std::string& endpoint, const uint64 routingId) -> ipc::Channel<zmq::message_t>
{
    auto& queues = dealerQueues(routingId);

    // Create the router's queues now so a dealer's first message has a place to wait.
    routerQueues(endpoint);

    return ipc::Channel<zmq::message_t>{ queues.incoming,
                                         queues.outgoing,
                                         [this, &queues, endpoint, routingId]()
                                         {
                                             pumpDealer(queues, endpoint, routingId);
                                         } };
}

auto ZMQService::pumpRouter(RouterQueues& router) -> void
{
    IPPMessage out;
    while (router.outgoing.try_dequeue(out))
    {
        dealerQueues(out.ipp.getRawIPP()).incoming.enqueue(zmq::message_t(out.payload));
    }
}

auto ZMQService::pumpDealer(DealerQueues& dealer, const std::string& endpoint, const uint64 routingId) -> void
{
    auto& router = routerQueues(endpoint);

    zmq::message_t out;
    while (dealer.outgoing.try_dequeue(out))
    {
        const auto* bytes = out.data<uint8>();
        router.incoming.enqueue(IPPMessage{ IPP(routingId), std::vector<uint8>(bytes, bytes + out.size()) });
    }
}
