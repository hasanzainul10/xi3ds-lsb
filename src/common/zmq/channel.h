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

#pragma once

#include <functional>
#include <utility>

#include <concurrentqueue.h>

namespace ipc
{

//
// ipc::Channel
//
//   A non-owning handle to one IPC endpoint's message queues.
//
template <typename MessageT>
class Channel
{
public:
    // onSend, when set, runs after each send. The in-process build uses it
    // to hand the message to its receiver, as it has no I/O thread.
    Channel(moodycamel::ConcurrentQueue<MessageT>& incoming, moodycamel::ConcurrentQueue<MessageT>& outgoing, std::function<void()> onSend = {})
    : incoming_(incoming)
    , outgoing_(outgoing)
    , onSend_(std::move(onSend))
    {
    }

    // Dequeue one inbound message. Returns false when none are available.
    [[nodiscard]] auto tryReceive(MessageT& out) -> bool
    {
        return incoming_.try_dequeue(out);
    }

    // Queue a message for the I/O thread to send.
    auto send(MessageT message) -> void
    {
        outgoing_.enqueue(std::move(message));
        if (onSend_)
        {
            onSend_();
        }
    }

private:
    moodycamel::ConcurrentQueue<MessageT>& incoming_;
    moodycamel::ConcurrentQueue<MessageT>& outgoing_;
    std::function<void()>                  onSend_;
};

} // namespace ipc
