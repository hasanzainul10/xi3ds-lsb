/*
===========================================================================

  Copyright (c) 2022 LandSandBoat Dev Teams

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

#include "common/macros.h"
#include "common/synchronized.h"
#include "common/timer.h"

#include "map/zone.h"

#include <functional>

#ifdef XI_3DS
// The 3DS build serves no HTTP status API.
class Scheduler;

class HTTPServer
{
public:
    explicit HTTPServer(Scheduler&, std::function<void(uint32 charId, xi::ZoneId zoneId)> = {})
    {
    }

    void stop()
    {
    }

    void LockingUpdate()
    {
    }
};
#else
#include <httplib.h>

class HTTPServer
{
public:
    // announceArrival: tells the map server of a zone that a character the PlayOnline lobby admitted is on its
    // way (lobby_api.h). Called on the main thread.
    explicit HTTPServer(Scheduler& scheduler, std::function<void(uint32 charId, xi::ZoneId zoneId)> announceArrival = {});
    ~HTTPServer();

    DISALLOW_COPY_AND_MOVE(HTTPServer);
    // Makes the blocking listen() on the worker thread return. Safe to call more than once.
    void stop();

    void LockingUpdate();

private:
    Scheduler&                     scheduler_;
    std::function<void(uint32, xi::ZoneId)> announceArrival_;
    httplib::Server                httpServer_;
    std::atomic<timer::time_point> lastUpdate_;

    struct APIDataCache
    {
        uint32                         activeSessionCount;
        uint32                         activeUniqueIPCount;
        std::array<uint32, MAX_ZONEID> zonePlayerCounts;
    };

    SynchronizedShared<APIDataCache> apiDataCache_;
};
#endif // XI_3DS
