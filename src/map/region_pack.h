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

#include "data/enums/zone.h"
#include "roam_region.h"

#include <cstdint>
#include <functional>
#include <string>

// Every zone's roam regions, triangulated when a card is made (3ds/tools/zone_bake.cpp).
//
// The 3DS shares one small heap between the game and this server, and after a while of play it has no large free
// block left. Decoding a zone's regions.yaml takes blocks of up to 2 MB. This file is read one region at a time.
//
// The file starts with a Header and a ZoneEntry for each zone. A zone's regions follow one another, each a
// RegionEntry, its name, and what RoamRegion::write stores.
namespace regionpack
{

inline constexpr const char* kPath      = "regions.pack";
inline constexpr const char* kStampPath = "data/stamp.txt";

struct Header
{
    char     magic[4];
    uint32_t zones;
    char     stamp[64]; // the data stamp the regions were made from
};

struct ZoneEntry
{
    uint32_t zone;
    uint32_t offset;
    uint32_t regions;
};

struct RegionEntry
{
    uint32_t nameSize;
    uint32_t bodySize;
};

inline constexpr char kMagic[4] = { 'X', 'R', 'G', '1' };

// The card's data stamp, or an empty string without one.
auto readStamp() -> std::string;

// Gives each of the zone's regions to add. False means that the pack does not cover this data, so the YAML has the answer.
auto load(xi::ZoneId zoneId, const std::function<void(std::string, RoamRegion)>& add) -> bool;

} // namespace regionpack
