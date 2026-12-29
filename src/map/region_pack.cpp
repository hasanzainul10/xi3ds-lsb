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

#include "region_pack.h"

#include "common/logging.h"

#include <cstdio>
#include <cstring>
#include <memory>
#include <new>
#include <vector>

namespace regionpack
{

namespace
{

struct CloseFile
{
    void operator()(std::FILE* file) const
    {
        std::fclose(file);
    }
};

using File = std::unique_ptr<std::FILE, CloseFile>;

constexpr uint32_t kMostZones = 1024;
constexpr uint32_t kMostName  = 256;

} // namespace

auto readStamp() -> std::string
{
    const File file(std::fopen(kStampPath, "rb"));
    if (!file)
    {
        return {};
    }

    std::string stamp(sizeof(Header::stamp), '\0');
    if (std::fread(stamp.data(), 1, stamp.size(), file.get()) != stamp.size())
    {
        return {};
    }
    return stamp;
}

auto load(const xi::ZoneId zoneId, const std::function<void(std::string, RoamRegion)>& add) -> bool
{
    const auto stamp = readStamp();
    const File file(std::fopen(kPath, "rb"));
    if (stamp.empty() || !file)
    {
        return false;
    }

    Header header{};
    if (std::fread(&header, sizeof(header), 1, file.get()) != 1 || std::memcmp(header.magic, kMagic, sizeof(kMagic)) != 0 ||
        std::memcmp(header.stamp, stamp.data(), sizeof(header.stamp)) != 0 || header.zones > kMostZones)
    {
        return false;
    }

    ZoneEntry zone{};
    bool      found = false;
    for (uint32_t i = 0; i < header.zones && !found; ++i)
    {
        if (std::fread(&zone, sizeof(zone), 1, file.get()) != 1)
        {
            return false;
        }
        found = zone.zone == static_cast<uint32_t>(zoneId);
    }
    if (!found)
    {
        // The pack covers this data, and the zone has no regions.
        return true;
    }

    long next = static_cast<long>(zone.offset);
    for (uint32_t i = 0; i < zone.regions; ++i)
    {
        RegionEntry entry{};
        if (std::fseek(file.get(), next, SEEK_SET) != 0 || std::fread(&entry, sizeof(entry), 1, file.get()) != 1 || entry.nameSize > kMostName)
        {
            ShowErrorFmt("{}: zone {} ends at region {} of {}", kPath, zone.zone, i, zone.regions);
            break;
        }
        next += static_cast<long>(sizeof(entry) + entry.nameSize + entry.bodySize);

        // One region too large for the heap costs only that region.
        try
        {
            std::string name(entry.nameSize, '\0');
            if (std::fread(name.data(), 1, name.size(), file.get()) == name.size())
            {
                if (auto region = RoamRegion::read(file.get()))
                {
                    add(std::move(name), std::move(*region));
                    continue;
                }
            }
            ShowErrorFmt("{}: region {} of zone {} does not read", kPath, i, zone.zone);
        }
        catch (const std::bad_alloc&)
        {
            ShowErrorFmt("{}: no memory for region {} of zone {} ({} bytes)", kPath, i, zone.zone, entry.bodySize);
        }
    }
    return true;
}

} // namespace regionpack
