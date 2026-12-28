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

#include "common/scheduler/scheduler.h"
#include "data/enums/zone.h"
#include "map_config.h"

class CZone;

// The 3DS has no room for the zone a player left beside the one they enter.
// These let the server free the first before it loads the second. They are
// apart from zone.h and zoneutils.h, which most of the server includes.
namespace zoneutils
{

// Held by each run of a zone's timers. A run can be suspended part way
// through, and the zone must outlive it.
class ZoneRun
{
public:
    explicit ZoneRun(const CZone* PZone);
    ~ZoneRun();

    ZoneRun(const ZoneRun&)                    = delete;
    auto operator=(const ZoneRun&) -> ZoneRun& = delete;

private:
    const CZone* PZone_;
};

auto IsZoneRunning(const CZone* PZone) -> bool;

// Call when a player has left leftZone for nextZone. Loads nextZone soon, in
// a task of its own, once leftZone is freed if that is now empty.
void LoadAfterLeaving(Scheduler& scheduler, MapConfig config, xi::ZoneId leftZone, xi::ZoneId nextZone);

} // namespace zoneutils
